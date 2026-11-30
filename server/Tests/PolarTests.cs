using System.Security.Cryptography;
using System.Text;

namespace GarminAchievements.Tests;

public class PolarTests
{
    private static readonly byte[] KeyMaterial = Enumerable.Repeat((byte)0x11, 32).ToArray();
    private static readonly string Secret = "whsec_" + Convert.ToBase64String(KeyMaterial);
    private static readonly DateTimeOffset Now = DateTimeOffset.FromUnixTimeSeconds(1_700_000_000);
    private const string Id = "msg_test";
    private const string Ts = "1700000000";

    private const string PaidOrder = """
        {"type":"order.paid","timestamp":"2026-11-30T00:00:00Z","data":{"id":"ord_123","status":"paid","currency":"usd","total_amount":799,"product_id":"prod_1","metadata":{"reference_id":"k7p3qx"},"customer":{"email":"b@x.y"}}}
        """;

    private static string Sign(byte[] key, string body, string? ts = null) =>
        "v1," + Convert.ToBase64String(HMACSHA256.HashData(key, Encoding.UTF8.GetBytes($"{Id}.{ts ?? Ts}.{body}")));

    [Fact]
    public void Signature_AcceptsStandardAndLegacyKeys_AndRejectsTampering()
    {
        Assert.True(Polar.VerifySignature(PaidOrder, Id, Ts, Sign(KeyMaterial, PaidOrder), Secret, Now));
        Assert.True(Polar.VerifySignature(PaidOrder, Id, Ts, Sign(Encoding.UTF8.GetBytes(Secret), PaidOrder), Secret, Now));
        Assert.True(Polar.VerifySignature(PaidOrder, Id, Ts, "v1,not-the-signature " + Sign(KeyMaterial, PaidOrder), Secret, Now));
        Assert.False(Polar.VerifySignature(PaidOrder + " ", Id, Ts, Sign(KeyMaterial, PaidOrder), Secret, Now));
        Assert.False(Polar.VerifySignature(PaidOrder, Id, Ts, Sign(KeyMaterial, PaidOrder), "whsec_" + Convert.ToBase64String(new byte[32]), Now));
        Assert.False(Polar.VerifySignature(PaidOrder, Id, Ts, Sign(KeyMaterial, PaidOrder), Secret, Now.AddMinutes(10)));
        Assert.False(Polar.VerifySignature(PaidOrder, null, Ts, Sign(KeyMaterial, PaidOrder), Secret, Now));
        Assert.False(Polar.VerifySignature(PaidOrder, Id, "nope", Sign(KeyMaterial, PaidOrder), Secret, Now));
        Assert.False(Polar.VerifySignature(PaidOrder, Id, Ts, "v1,zz", Secret, Now));
        Assert.False(Polar.VerifySignature(PaidOrder, Id, Ts, null, Secret, Now));
    }

    [Fact]
    public void Parse_ReadsPaidOrderReferenceAndCents()
    {
        var o = Polar.Parse(PaidOrder);
        Assert.NotNull(o);
        Assert.Equal("order.paid", o!.EventName);
        Assert.Equal("ord_123", o.OrderId);
        Assert.Equal("paid", o.Status);
        Assert.Equal(7.99, o.TotalAmount);
        Assert.Equal("usd", o.Currency);
        Assert.Equal("K7P3QX", o.Code);
        Assert.Equal("b@x.y", o.Email);
        Assert.Equal("prod_1", o.ProductId);
    }

    [Fact]
    public void Parse_ReadsFullAndPartialRefundStatuses()
    {
        var full = Polar.Parse(PaidOrder.Replace("order.paid", "order.refunded").Replace("\"paid\"", "\"refunded\""));
        Assert.Equal("order.refunded", full!.EventName);
        Assert.Equal("refunded", full.Status);
        Assert.Equal("ord_123", full.OrderId);
        var partial = Polar.Parse(PaidOrder.Replace("order.paid", "order.refunded").Replace("\"paid\"", "\"partially_refunded\""));
        Assert.Equal("partially_refunded", partial!.Status);
        Assert.Equal("K7P3QX", partial.Code);
    }

    [Fact]
    public void Parse_ToleratesMissingMetadata_AndGarbage()
    {
        var o = Polar.Parse("""{"type":"order.paid","data":{"id":"1","status":"pending","total_amount":100}}""");
        Assert.NotNull(o);
        Assert.Null(o!.Code);
        Assert.Equal(1.00, o.TotalAmount);
        Assert.Null(o.Currency);
        Assert.Null(Polar.Parse("not json"));
        Assert.Null(Polar.Parse("""{"type":"order.paid"}"""));
        Assert.Null(Polar.Parse("""{"data":{"id":"1"}}"""));
    }

    [Fact]
    public void CheckoutUrl_CarriesReferenceAndOptionalDiscount()
    {
        var u = Polar.CheckoutUrl("https://buy.example/polar_cl_test", "K7P3QX", null);
        Assert.Equal("https://buy.example/polar_cl_test?reference_id=K7P3QX", u);
        var d = Polar.CheckoutUrl("https://buy.example/polar_cl_test?theme=dark", "K7P3QX", "HALF OFF");
        Assert.Equal("https://buy.example/polar_cl_test?theme=dark&reference_id=K7P3QX&discount_code=HALF%20OFF", d);
    }

    [Fact]
    public void Settings_NeedUrlAndSecret_ProductIdIsOptional()
    {
        Assert.Null(Polar.Settings.FromEnvironment(n => n == "POLAR_CHECKOUT_URL" ? "https://x" : null));
        var s = Polar.Settings.FromEnvironment(n => n switch
        {
            "POLAR_CHECKOUT_URL" => "https://x ",
            "POLAR_WEBHOOK_SECRET" => " whsec_abc ",
            "POLAR_PRODUCT_ID" => " prod ",
            _ => null,
        });
        Assert.Equal("https://x", s!.CheckoutUrl);
        Assert.Equal("whsec_abc", s.WebhookSecret);
        Assert.Equal("prod", s.ProductId);
        Assert.Null(Polar.Settings.FromEnvironment(n => n switch
        {
            "POLAR_CHECKOUT_URL" => "https://x",
            "POLAR_WEBHOOK_SECRET" => "s",
            _ => null,
        })!.ProductId);
    }

    [Fact]
    public void Checkout_StaysOnLemonSqueezyUntilPolarIsSelected()
    {
        var hosted = new HostedSettings { Enabled = true, UnlockUrl = "u" };
        Func<string, string?> both = n => n switch
        {
            "DATA_DIR" => "/d", "ADMIN_KEY" => "k",
            "LEMONSQUEEZY_CHECKOUT_URL" => "https://ls.example/buy", "LEMONSQUEEZY_WEBHOOK_SECRET" => "ls",
            "POLAR_CHECKOUT_URL" => "https://buy.example/link", "POLAR_WEBHOOK_SECRET" => "polar",
            _ => null,
        };
        Assert.Empty(StartupConfig.ValidateHosted(hosted, both));
        Assert.Equal(CheckoutProvider.LemonSqueezy, StartupConfig.ResolveCheckout(both));

        Func<string, string?> polar = n => n switch
        {
            "DATA_DIR" => "/d", "ADMIN_KEY" => "k",
            "LEMONSQUEEZY_CHECKOUT_URL" => "https://ls.example/buy", "LEMONSQUEEZY_WEBHOOK_SECRET" => "ls",
            "POLAR_CHECKOUT_URL" => "https://buy.example/link", "POLAR_WEBHOOK_SECRET" => "polar",
            "PAYMENT_PROVIDER" => "polar",
            _ => null,
        };
        Assert.Empty(StartupConfig.ValidateHosted(hosted, polar));
        Assert.Equal(CheckoutProvider.Polar, StartupConfig.ResolveCheckout(polar));
        Assert.Equal("Polar", StartupConfig.MerchantName(CheckoutProvider.Polar));
    }

    [Fact]
    public void Config_RejectsHalfSetPolar_AndPolarFlagWithoutSecrets()
    {
        var hosted = new HostedSettings { Enabled = true, UnlockUrl = "u" };
        Func<string, string?> half = n => n switch
        {
            "DATA_DIR" => "/d", "ADMIN_KEY" => "k",
            "POLAR_CHECKOUT_URL" => "https://buy.example/link", _ => null,
        };
        Assert.Contains(StartupConfig.ValidateHosted(hosted, half), e => e.Contains("POLAR_WEBHOOK_SECRET"));

        Func<string, string?> flagged = n => n switch
        {
            "DATA_DIR" => "/d", "ADMIN_KEY" => "k",
            "PAYMENT_PROVIDER" => "polar", _ => null,
        };
        Assert.Contains(StartupConfig.ValidateHosted(hosted, flagged), e => e.Contains("PAYMENT_PROVIDER=polar"));
        Assert.Equal(CheckoutProvider.None, StartupConfig.ResolveCheckout(flagged));
    }

    [Fact]
    public void Pages_NameTheSelectedMerchant()
    {
        var html = LegalPages.Terms(new HostedSettings { PriceUsd = 7.99, TrialDays = 7, LicenseYears = 3, AiPerDay = 6 }, "a@b.c", "Polar");
        Assert.Contains("Polar", html);
        Assert.DoesNotContain("{{", html);
        Assert.Contains("Lemon Squeezy", LegalPages.Refunds(new HostedSettings { PriceUsd = 7.99 }, "a@b.c"));
    }
}
