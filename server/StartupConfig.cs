namespace GarminAchievements;

/// <summary>Env-var driven setup checks, so a misconfigured deploy fails loudly at start instead of quietly
/// serving fallback text (or, with no shared key, letting anyone spend the owner's API credit).</summary>
public static class StartupConfig
{
    /// <summary>LLM_PROVIDER=anthropic|deepseek|openrouter picks the provider (case-insensitive name from
    /// appsettings "Providers"). Llm__ActiveProvider also works, via normal ASP.NET config binding.</summary>
    public static void ApplyProvider(LlmSettings settings, Func<string, string?> env)
    {
        var wanted = env("LLM_PROVIDER");
        if (string.IsNullOrWhiteSpace(wanted)) return;
        settings.ActiveProvider = settings.Providers.Keys
            .FirstOrDefault(k => k.Equals(wanted.Trim(), StringComparison.OrdinalIgnoreCase))
            ?? throw new InvalidOperationException(
                $"LLM_PROVIDER='{wanted}' is not one of: {string.Join(", ", settings.Providers.Keys)}.");
    }

    /// <summary>Problems that should stop the server from starting. Empty = fine.</summary>
    public static List<string> Validate(LlmSettings settings, Func<string, string?> env)
    {
        var errors = new List<string>();

        if (!settings.Providers.TryGetValue(settings.ActiveProvider, out var p))
            errors.Add($"Active provider '{settings.ActiveProvider}' is not configured. Options: {string.Join(", ", settings.Providers.Keys)}.");
        else if (string.IsNullOrWhiteSpace(env(p.ApiKeyEnv)))
            errors.Add($"{p.ApiKeyEnv} is not set, so {settings.ActiveProvider} can't be called. Set it as a secret (setup does this for you).");

        var allowNoKey = string.Equals(env("ALLOW_NO_WATCH_KEY"), "true", StringComparison.OrdinalIgnoreCase);
        if (string.IsNullOrWhiteSpace(env("WATCH_SHARED_KEY")) && !allowNoKey)
            errors.Add("WATCH_SHARED_KEY is not set: anyone could use your API credit. Set it (setup generates one), " +
                       "or ALLOW_NO_WATCH_KEY=true for local testing only.");

        return errors;
    }

    /// <summary>Hosted mode needs a public unlock address (it is printed on the watch) and somewhere to keep the
    /// licence database. A payment provider is optional (coupon-only distribution works without one).</summary>
    public static List<string> ValidateHosted(HostedSettings hosted, Func<string, string?> env)
    {
        var errors = new List<string>();
        if (!hosted.Enabled) return errors;
        if (string.IsNullOrWhiteSpace(hosted.UnlockUrl))
            errors.Add("HOSTED=true needs HOSTED_UNLOCK_URL (the unlock page address shown on the watch, e.g. watchcrawler.fly.dev/unlock).");
        if (string.IsNullOrWhiteSpace(env("DATA_DIR")))
            errors.Add("HOSTED=true needs DATA_DIR (a mounted volume): licences live in DATA_DIR/licenses.db.");
        if (string.IsNullOrWhiteSpace(env("ADMIN_KEY")))
            errors.Add("HOSTED=true needs ADMIN_KEY (a long random secret for the /admin endpoints and /usage).");
        var paypal = Pair(env, "PAYPAL_CLIENT_ID", "PAYPAL_CLIENT_SECRET");
        var lemon = Pair(env, "LEMONSQUEEZY_CHECKOUT_URL", "LEMONSQUEEZY_WEBHOOK_SECRET");
        var polar = Pair(env, "POLAR_CHECKOUT_URL", "POLAR_WEBHOOK_SECRET");
        if (paypal == PairState.Half)
            errors.Add("Set both PAYPAL_CLIENT_ID and PAYPAL_CLIENT_SECRET, or neither.");
        if (lemon == PairState.Half)
            errors.Add("Set both LEMONSQUEEZY_CHECKOUT_URL and LEMONSQUEEZY_WEBHOOK_SECRET, or neither.");
        if (polar == PairState.Half)
            errors.Add("Set both POLAR_CHECKOUT_URL and POLAR_WEBHOOK_SECRET, or neither.");

        var wanted = env("PAYMENT_PROVIDER")?.Trim();
        if (!string.IsNullOrEmpty(wanted) && wanted.ToLowerInvariant() is not ("polar" or "paypal" or "lemonsqueezy" or "lemon"))
            errors.Add("PAYMENT_PROVIDER must be polar, lemonsqueezy, or paypal.");
        else if (wanted?.Equals("polar", StringComparison.OrdinalIgnoreCase) == true && polar == PairState.Missing)
            errors.Add("PAYMENT_PROVIDER=polar needs both POLAR_CHECKOUT_URL and POLAR_WEBHOOK_SECRET.");
        else if (wanted is not null && wanted.Equals("paypal", StringComparison.OrdinalIgnoreCase) && paypal == PairState.Missing)
            errors.Add("PAYMENT_PROVIDER=paypal needs both PAYPAL_CLIENT_ID and PAYPAL_CLIENT_SECRET.");
        else if (IsLemon(wanted) && lemon == PairState.Missing)
            errors.Add("PAYMENT_PROVIDER=lemonsqueezy needs both LEMONSQUEEZY_CHECKOUT_URL and LEMONSQUEEZY_WEBHOOK_SECRET.");
        else if (string.IsNullOrEmpty(wanted) && paypal == PairState.Complete && (lemon == PairState.Complete || polar == PairState.Complete))
            errors.Add("Pick one payment provider: set PAYMENT_PROVIDER, or configure only one of Polar, Lemon Squeezy, or PayPal.");
        return errors;
    }

    /// <summary>Which checkout the unlock page links to. Polar (<c>PAYMENT_PROVIDER=polar</c>) is the live
    /// checkout. Unset <c>PAYMENT_PROVIDER</c> selects the legacy Lemon Squeezy provider when that pair is
    /// set, otherwise Polar, otherwise PayPal. PayPal is used only when it is the provider selected, and not
    /// while a Lemon Squeezy or Polar pair is set and the provider is unset. An unknown provider name resolves to
    /// <see cref="CheckoutProvider.None"/>; <see cref="ValidateHosted"/> rejects it at startup.</summary>
    public static CheckoutProvider ResolveCheckout(Func<string, string?> env)
    {
        var paypal = Pair(env, "PAYPAL_CLIENT_ID", "PAYPAL_CLIENT_SECRET") == PairState.Complete;
        var lemon = Pair(env, "LEMONSQUEEZY_CHECKOUT_URL", "LEMONSQUEEZY_WEBHOOK_SECRET") == PairState.Complete;
        var polar = Pair(env, "POLAR_CHECKOUT_URL", "POLAR_WEBHOOK_SECRET") == PairState.Complete;
        var wanted = env("PAYMENT_PROVIDER")?.Trim();
        if (string.IsNullOrEmpty(wanted))
        {
            if (lemon) return CheckoutProvider.LemonSqueezy;
            if (polar) return CheckoutProvider.Polar;
            if (paypal) return CheckoutProvider.PayPal;
            return CheckoutProvider.None;
        }
        return wanted.ToLowerInvariant() switch
        {
            "polar" when polar => CheckoutProvider.Polar,
            "paypal" when paypal => CheckoutProvider.PayPal,
            "lemonsqueezy" or "lemon" when lemon => CheckoutProvider.LemonSqueezy,
            _ => CheckoutProvider.None,
        };
    }

    /// <summary>Name used on the public pages for the checkout <see cref="ResolveCheckout"/> selected.</summary>
    public static string MerchantName(CheckoutProvider provider) => provider switch
    {
        CheckoutProvider.Polar => "Polar",
        CheckoutProvider.PayPal => "PayPal",
        _ => "Lemon Squeezy",
    };

    private static bool IsLemon(string? wanted) =>
        wanted is not null && (wanted.Equals("lemonsqueezy", StringComparison.OrdinalIgnoreCase)
            || wanted.Equals("lemon", StringComparison.OrdinalIgnoreCase));

    private enum PairState { Missing, Half, Complete }

    private static PairState Pair(Func<string, string?> env, string a, string b)
    {
        var hasA = !string.IsNullOrWhiteSpace(env(a));
        var hasB = !string.IsNullOrWhiteSpace(env(b));
        if (hasA && hasB) return PairState.Complete;
        if (hasA || hasB) return PairState.Half;
        return PairState.Missing;
    }
}

/// <summary>Checkout the unlock page sends a buyer to. <see cref="None"/> is coupons only.</summary>
public enum CheckoutProvider
{
    None,
    LemonSqueezy,
    Polar,
    PayPal,
}
