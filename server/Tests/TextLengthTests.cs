using System.Text.Json;
using System.Text.RegularExpressions;

namespace GarminAchievements.Tests;

/// <summary>Short text is the first line of defence against text running off the round screen (the watch's ChordFit
/// is the second): the model is held to LlmSettings' limits, and the lines the watch and server write themselves
/// must obey the same limits.</summary>
public class TextLengthTests
{
    private static readonly LlmSettings Limits = new();

    private static string Repo()
    {
        for (var d = new DirectoryInfo(AppContext.BaseDirectory); d is not null; d = d.Parent)
            if (Directory.Exists(Path.Combine(d.FullName, "watch", "resources", "textbank")))
                return d.FullName;
        throw new DirectoryNotFoundException("watch/resources/textbank not found above the test directory.");
    }

    private static IEnumerable<string> Overruns(string where, string title, string text, string reward)
    {
        if (title.Length > Limits.MaxTitleChars) yield return $"{where}: title {title.Length} > {Limits.MaxTitleChars}: {title}";
        if (text.Length > Limits.MaxTextChars) yield return $"{where}: text {text.Length} > {Limits.MaxTextChars}: {text}";
        if (reward.Length > Limits.MaxRewardChars) yield return $"{where}: reward {reward.Length} > {Limits.MaxRewardChars}: {reward}";
    }

    [Fact]
    public void ServerFallbackBank_FitsTheLimits() =>
        Assert.Empty(AchievementGenerator.FallbackBank.SelectMany(f => Overruns("fallback", f.Title, f.Text, f.Reward)));

    [Fact]
    public void WatchTextBank_FitsTheLimits()
    {
        var xml = File.ReadAllText(Path.Combine(Repo(), "watch", "resources", "textbank", "textbank.xml"));
        // $1$ km ("12.3"), $2$ time ("1h 05m"), $3$ pace ("5:40"), $4$ sport word: sized for typical values.
        string Fill(string s) => s.Replace("$1$", "12.3").Replace("$2$", "1h 05m").Replace("$3$", "5:40").Replace("$4$", "run");

        var bad = new List<string>();
        var banks = Regex.Matches(xml, @"<jsonData id=""(\w+)""[^>]*>(.*?)</jsonData>", RegexOptions.Singleline);
        Assert.NotEmpty(banks);
        foreach (Match bank in banks)
            foreach (var line in JsonSerializer.Deserialize<string[][]>(bank.Groups[2].Value)!)
                bad.AddRange(Overruns(bank.Groups[1].Value, Fill(line[0]), Fill(line[1]), Fill(line[2])));
        Assert.Empty(bad);
    }

    [Fact]
    public void PromptStatesTheConfiguredLimits()
    {
        var prompt = PromptBuilder.System(Limits);
        Assert.Contains($"title <= {Limits.MaxTitleChars} chars", prompt);
        Assert.Contains($"text <= {Limits.MaxTextChars} chars", prompt);
        Assert.Contains($"reward <= {Limits.MaxRewardChars} chars", prompt);
    }
}
