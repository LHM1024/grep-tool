[CmdletBinding()]
param(
    [string]$Sample = "",
    [string]$Pattern = "BENCHMARK_NEEDLE_7F3A9C",
    [ValidateRange(1, 1000)][int]$Rounds = 7,
    [ValidateRange(0, 100)][int]$Warmup = 2
)
$ErrorActionPreference = "Stop"
$projectRoot = Split-Path -Parent $PSScriptRoot
$tool = Join-Path $projectRoot "grep.exe"
if ([string]::IsNullOrEmpty($Sample)) {
    $Sample = Join-Path $projectRoot "samples\benchmark.txt"
} elseif (-not [IO.Path]::IsPathRooted($Sample)) {
    $Sample = Join-Path (Get-Location).Path $Sample
}
$Sample = [IO.Path]::GetFullPath($Sample)
if (-not [IO.File]::Exists($Sample)) { throw "Sample file not found: $Sample" }
if (-not [IO.File]::Exists($tool)) { throw "grep.exe not found: $tool" }
if ([string]::IsNullOrEmpty($Pattern)) { throw "Pattern must not be empty." }
$native = Join-Path $env:SystemRoot "System32\findstr.exe"
if (-not [IO.File]::Exists($native)) {
    $command = Get-Command findstr.exe -ErrorAction SilentlyContinue
    if ($null -eq $command) { throw "findstr.exe not found." }
    $native = $command.Source
}
$csharp = @'
using System;
using System.Diagnostics;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
public sealed class SearchTiming {
    public string Label;
    public int ExitCode;
    public double Milliseconds;
    public long OutputBytes;
    public long OutputLines;
    public string OutputSha256;
    public string ErrorDetail;
}
public sealed class ParallelSearchResult {
    public double ParallelMilliseconds;
    public SearchTiming Native;
    public SearchTiming Tool;
}
public static class ParallelSearchBenchmark {
    private static string QuoteArgument(string value) {
        if (value.Length == 0) return "\"\"";
        bool needsQuotes = false;
        for (int i = 0; i < value.Length; i++) {
            char c = value[i];
            if (c == ' ' || c == '\t' || c == '\n' || c == '\v' || c == '"') {
                needsQuotes = true;
                break;
            }
        }
        if (!needsQuotes) return value;
        StringBuilder result = new StringBuilder();
        result.Append('"');
        int backslashes = 0;
        foreach (char c in value) {
            if (c == '\\') {
                backslashes++;
            } else if (c == '"') {
                result.Append('\\', backslashes*2+1);
                result.Append('"');
                backslashes = 0;
            } else {
                result.Append('\\', backslashes);
                backslashes = 0;
                result.Append(c);
            }
        }
        result.Append('\\', backslashes*2);
        result.Append('"');
        return result.ToString();
    }
    private static string BuildArguments(string[] arguments) {
        StringBuilder result = new StringBuilder();
        for (int i = 0; i < arguments.Length; i++) {
            if (i > 0) result.Append(' ');
            result.Append(QuoteArgument(arguments[i]));
        }
        return result.ToString();
    }
    private static SearchTiming RunOne(string label, string executable, string[] arguments, Barrier barrier) {
        SearchTiming timing = new SearchTiming();
        timing.Label = label;
        timing.ExitCode = -1;
        timing.ErrorDetail = "";
        barrier.SignalAndWait();
        Stopwatch stopwatch = Stopwatch.StartNew();
        try {
            ProcessStartInfo info = new ProcessStartInfo();
            info.FileName = executable;
            info.Arguments = BuildArguments(arguments);
            info.UseShellExecute = false;
            info.CreateNoWindow = true;
            info.RedirectStandardOutput = true;
            info.RedirectStandardError = true;
            using (Process process = new Process()) {
                process.StartInfo = info;
                process.Start();
                MemoryStream output = new MemoryStream();
                MemoryStream error = new MemoryStream();
                Task outputTask = Task.Run(delegate { process.StandardOutput.BaseStream.CopyTo(output); });
                Task errorTask = Task.Run(delegate { process.StandardError.BaseStream.CopyTo(error); });
                process.WaitForExit();
                Task.WaitAll(outputTask, errorTask);
                timing.ExitCode = process.ExitCode;
                byte[] outputBytes = output.ToArray();
                timing.OutputBytes = outputBytes.LongLength;
                long lineCount = 0;
                for (int index = 0; index < outputBytes.Length; index++) {
                    if (outputBytes[index] == 10) lineCount++;
                }
                timing.OutputLines = lineCount;
                using (SHA256 sha = SHA256.Create()) {
                    timing.OutputSha256 = BitConverter.ToString(sha.ComputeHash(outputBytes)).Replace("-", "").ToLowerInvariant();
                }
                timing.ErrorDetail = Encoding.UTF8.GetString(error.ToArray()).Trim();
            }
        } catch (Exception exception) {
            timing.ErrorDetail = exception.GetType().Name + ": " + exception.Message;
        }
        stopwatch.Stop();
        timing.Milliseconds = stopwatch.Elapsed.TotalMilliseconds;
        return timing;
    }
    public static ParallelSearchResult Run(string nativeExe, string[] nativeArgs, string toolExe, string[] toolArgs) {
        using (Barrier barrier = new Barrier(3)) {
            ParallelSearchResult result = new ParallelSearchResult();
            Thread nativeThread = new Thread(new ThreadStart(delegate { result.Native = RunOne("native", nativeExe, nativeArgs, barrier); }));
            Thread toolThread = new Thread(new ThreadStart(delegate { result.Tool = RunOne("tool", toolExe, toolArgs, barrier); }));
            nativeThread.IsBackground = true;
            toolThread.IsBackground = true;
            nativeThread.Start();
            toolThread.Start();
            Stopwatch parallel = Stopwatch.StartNew();
            barrier.SignalAndWait();
            nativeThread.Join();
            toolThread.Join();
            parallel.Stop();
            result.ParallelMilliseconds = parallel.Elapsed.TotalMilliseconds;
            return result;
        }
    }
}
'@
if (-not ("ParallelSearchBenchmark" -as [type])) {
    Add-Type -TypeDefinition $csharp -Language CSharp
}
function Format-Ms([double]$Value) {
    return $Value.ToString("F2", [Globalization.CultureInfo]::InvariantCulture)
}
function Get-Median([double[]]$Values) {
    $sorted = @($Values | Sort-Object)
    $middle = [int][Math]::Floor($sorted.Count/2)
    if ($sorted.Count % 2 -eq 1) { return [double]$sorted[$middle] }
    return ([double]$sorted[$middle-1]+[double]$sorted[$middle])/2.0
}
function Assert-Pair($Result) {
    if ($Result.Native.ErrorDetail -ne "" -or $Result.Tool.ErrorDetail -ne "") {
        throw ("Process error: findstr='{0}' grep.exe='{1}'" -f $Result.Native.ErrorDetail,$Result.Tool.ErrorDetail)
    }
    if ($Result.Native.ExitCode -ne $Result.Tool.ExitCode) {
        throw ("Exit code mismatch: findstr={0} grep.exe={1}" -f $Result.Native.ExitCode,$Result.Tool.ExitCode)
    }
    if ($Result.Native.ExitCode -ne 0 -and $Result.Native.ExitCode -ne 1) {
        throw ("Unexpected exit code: {0}" -f $Result.Native.ExitCode)
    }
    if ($Result.Native.OutputBytes -ne $Result.Tool.OutputBytes -or $Result.Native.OutputSha256 -ne $Result.Tool.OutputSha256) {
        throw ("Output mismatch: findstr bytes={0} sha256={1}; grep.exe bytes={2} sha256={3}" -f $Result.Native.OutputBytes,$Result.Native.OutputSha256,$Result.Tool.OutputBytes,$Result.Tool.OutputSha256)
    }
}
$nativeArgs = [string[]]@("/L","/C:$Pattern",$Sample)
$toolArgs = [string[]]@($Sample,$Pattern)
$sampleInfo = Get-Item -LiteralPath $Sample
Write-Output "Windows parallel literal search benchmark"
Write-Output ("sample: {0} ({1} bytes)" -f $Sample,$sampleInfo.Length)
Write-Output ("pattern: {0}" -f $Pattern)
Write-Output ("rounds: {0} measured + {1} warmup; each round runs findstr.exe and grep.exe on two threads" -f $Rounds,$Warmup)
for ($index = 1; $index -le $Warmup; $index++) {
    $result = [ParallelSearchBenchmark]::Run($native,$nativeArgs,$tool,$toolArgs)
    Assert-Pair $result
    Write-Output ("warmup {0}/{1}: findstr={2} ms  grep.exe={3} ms  parallel={4} ms  matches={5}" -f $index,$Warmup,(Format-Ms $result.Native.Milliseconds),(Format-Ms $result.Tool.Milliseconds),(Format-Ms $result.ParallelMilliseconds),$result.Native.OutputLines)
}
$results = @()
for ($index = 1; $index -le $Rounds; $index++) {
    $result = [ParallelSearchBenchmark]::Run($native,$nativeArgs,$tool,$toolArgs)
    Assert-Pair $result
    $results += $result
    Write-Output ("round {0}/{1}: findstr={2} ms  grep.exe={3} ms  parallel={4} ms  matches={5}" -f $index,$Rounds,(Format-Ms $result.Native.Milliseconds),(Format-Ms $result.Tool.Milliseconds),(Format-Ms $result.ParallelMilliseconds),$result.Native.OutputLines)
}
$series = @(
    [pscustomobject]@{Name="findstr";Values=[double[]]@($results | ForEach-Object { $_.Native.Milliseconds })},
    [pscustomobject]@{Name="grep.exe";Values=[double[]]@($results | ForEach-Object { $_.Tool.Milliseconds })},
    [pscustomobject]@{Name="parallel";Values=[double[]]@($results | ForEach-Object { $_.ParallelMilliseconds })}
)
Write-Output ""
Write-Output ("Summary (ms, {0} measured rounds; warmups excluded):" -f $Rounds)
Write-Output ("{0,-10} {1,12} {2,12} {3,12}" -f "series","mean","median","min")
foreach ($entry in $series) {
    $stats = $entry.Values | Measure-Object -Average -Minimum
    Write-Output ("{0,-10} {1,12} {2,12} {3,12}" -f $entry.Name,(Format-Ms $stats.Average),(Format-Ms (Get-Median $entry.Values)),(Format-Ms $stats.Minimum))
}
$first = $results[0]
Write-Output ("Output check: PASS (byte-identical stdout, {0} matching lines, SHA-256 {1})" -f $first.Native.OutputLines,$first.Native.OutputSha256)
