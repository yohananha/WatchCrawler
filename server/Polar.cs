using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace GarminAchievements;

/// <summary>Polar as merchant of record for the one-time unlock. The buyer is sent to a Checkout Link with the
/// watch code in <c>reference_id</c> (Polar stores that query parameter on the checkout metadata, under the key
/// <c>reference_id</c>, and copies it onto the order). A signed <c>order.paid</c> webhook licenses the device for
/// <see cref="HostedSettings.LicenseYears"/> years; <c>order.refunded</c> with status <c>refunded</c> takes those
/// years back. Status <c>partially_refunded</c> keeps them.
/// Env: <c>POLAR_CHECKOUT_URL</c> (the checkout link), <c>POLAR_WEBHOOK_SECRET</c> (the secret Polar generates for
/// the endpoint), optional <c>POLAR_PRODUCT_ID</c>.</summary>
public static class Polar
{
    /// <summary>Polar's own verifier rejects timestamps more than 5 minutes off the server clock.</summary>
    public static readonly TimeSpan SignatureWindow = TimeSpan.FromMinutes(5);

    public sealed record Settings(string CheckoutUrl, string WebhookSecret, string? ProductId)
    {
        public static Settings? FromEnvironment(Func<string, string?> env)
        {
            var url = env("POLAR_CHECKOUT_URL");
            var secret = env("POLAR_WEBHOOK_SECRET");
            if (string.IsNullOrWhiteSpace(url) || string.IsNullOrWhiteSpace(secret)) return null;
            var product = env("POLAR_PRODUCT_ID");
            return new(url.Trim(), secret.Trim(), string.IsNullOrWhiteSpace(product) ? null : product.Trim());
        }
    }

    /// <summary>What we need from an order webhook. <see cref="TotalAmount"/> is <c>total_amount</c> in major units
    /// (cents divided by 100) of <see cref="Currency"/>. Polar does not send a separate USD total.</summary>
    public sealed record WebhookOrder(
        string EventName, string OrderId, string Status, double TotalAmount, string? Currency,
        string? Code, string? Email, string? ProductId);

    /// <summary>Checkout Link URL for one visit. <c>reference_id</c> is saved on the session and copied to the
    /// order; <c>discount_code</c> prefills a Polar discount that has a code (the link must allow discount codes).</summary>
    public static string CheckoutUrl(string baseUrl, string code, string? discountCode)
    {
        var sep = baseUrl.Contains('?') ? "&" : "?";
        var url = $"{baseUrl}{sep}reference_id={Uri.EscapeDataString(code)}";
        if (!string.IsNullOrWhiteSpace(discountCode))
            url += $"&discount_code={Uri.EscapeDataString(discountCode.Trim())}";
        return url;
    }

    /// <summary>Standard Webhooks: <c>webhook-signature</c> is one or more <c>v1,</c> base64 HMAC-SHA256 values
    /// over <c>{webhook-id}.{webhook-timestamp}.{raw body}</c>, separated by spaces. Polar signs secrets generated
    /// on or after 2026-09-08 UTC with the base64-decoded material after <c>whsec_</c>, and older secrets with the
    /// UTF-8 bytes of the whole secret string. Either key is accepted, which is what a new endpoint and an older
    /// one both need. The timestamp has to be within <see cref="SignatureWindow"/> of <paramref name="now"/>.</summary>
    public static bool VerifySignature(
        string rawBody, string? webhookId, string? webhookTimestamp, string? webhookSignature, string secret,
        DateTimeOffset? now = null)
    {
        if (string.IsNullOrWhiteSpace(webhookId) || string.IsNullOrWhiteSpace(webhookTimestamp)
            || string.IsNullOrWhiteSpace(webhookSignature) || string.IsNullOrEmpty(secret))
            return false;
        var tsText = webhookTimestamp.Trim();
        if (!long.TryParse(tsText, NumberStyles.Integer, CultureInfo.InvariantCulture, out var unix)) return false;
        DateTimeOffset stamped;
        try { stamped = DateTimeOffset.FromUnixTimeSeconds(unix); }
        catch (ArgumentOutOfRangeException) { return false; }
        var clock = now ?? DateTimeOffset.UtcNow;
        if (stamped < clock - SignatureWindow || stamped > clock + SignatureWindow) return false;

        var signed = Encoding.UTF8.GetBytes($"{webhookId.Trim()}.{tsText}.{rawBody}");
        var keys = SignatureKeys(secret);
        foreach (var part in webhookSignature.Split(' ', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
        {
            var comma = part.IndexOf(',');
            if (comma <= 0 || !part[..comma].Equals("v1", StringComparison.Ordinal)) continue;
            byte[] given;
            try { given = Convert.FromBase64String(part[(comma + 1)..]); }
            catch (FormatException) { continue; }
            foreach (var key in keys)
            {
                var expected = HMACSHA256.HashData(key, signed);
                if (expected.Length == given.Length && CryptographicOperations.FixedTimeEquals(expected, given))
                    return true;
            }
        }
        return false;
    }

    /// <summary>Raw JSON webhook: <c>type</c>, <c>timestamp</c>, and the order in <c>data</c>. The watch code is
    /// <c>data.metadata.reference_id</c>. Returns null when the body is not that shape.</summary>
    public static WebhookOrder? Parse(string json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object
                || !root.TryGetProperty("type", out var typeEl) || typeEl.ValueKind != JsonValueKind.String
                || typeEl.GetString() is not { Length: > 0 } eventName
                || !root.TryGetProperty("data", out var data) || data.ValueKind != JsonValueKind.Object
                || !data.TryGetProperty("id", out var idEl) || idEl.ValueKind != JsonValueKind.String
                || idEl.GetString() is not { Length: > 0 } id)
                return null;

            var status = data.TryGetProperty("status", out var st) && st.ValueKind == JsonValueKind.String
                ? st.GetString() ?? "" : "";
            double total = 0;
            if (data.TryGetProperty("total_amount", out var amount) && amount.ValueKind == JsonValueKind.Number)
                total = amount.GetDouble() / 100.0;
            var currency = data.TryGetProperty("currency", out var cur) && cur.ValueKind == JsonValueKind.String
                ? cur.GetString() : null;
            string? code = null;
            if (data.TryGetProperty("metadata", out var meta) && meta.ValueKind == JsonValueKind.Object
                && meta.TryGetProperty("reference_id", out var reference) && reference.ValueKind == JsonValueKind.String)
            {
                var normalized = Licensing.NormalizeCode(reference.GetString());
                code = normalized.Length == 0 ? null : normalized;
            }
            string? email = null;
            if (data.TryGetProperty("customer", out var customer) && customer.ValueKind == JsonValueKind.Object
                && customer.TryGetProperty("email", out var em) && em.ValueKind == JsonValueKind.String)
                email = em.GetString();
            var productId = data.TryGetProperty("product_id", out var pid) && pid.ValueKind == JsonValueKind.String
                ? pid.GetString() : null;
            return new WebhookOrder(eventName, id, status, Math.Round(total, 2), currency, code, email, productId);
        }
        catch (Exception ex) when (ex is JsonException or KeyNotFoundException or InvalidOperationException)
        {
            return null;
        }
    }

    /// <summary>Legacy key first (UTF-8 of the full secret), then the Standard Webhooks key (base64 after
    /// <c>whsec_</c>). A secret that is not valid base64 only yields the legacy key.</summary>
    private static byte[][] SignatureKeys(string secret)
    {
        var legacy = Encoding.UTF8.GetBytes(secret);
        var material = secret.StartsWith("whsec_", StringComparison.Ordinal) ? secret["whsec_".Length..] : secret;
        if (material.Length == 0) return [legacy];
        var pad = (4 - material.Length % 4) % 4;
        try
        {
            var decoded = Convert.FromBase64String(pad == 0 ? material : material + new string('=', pad));
            return decoded.Length == 0 ? [legacy] : [legacy, decoded];
        }
        catch (FormatException)
        {
            // Not a Standard Webhooks secret. The legacy key is the one Polar used before 2026-09-08.
            return [legacy];
        }
    }
}
