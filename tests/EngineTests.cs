using System;
using System.IO;
using WinHealthAudit;

sealed class EngineTests : IHealthCheck
{
    private readonly bool fail;
    public EngineTests(bool fail) { this.fail = fail; }
    public string Name { get { return fail ? "broken" : "healthy"; } }
    public CheckResult Run(AuditContext context)
    {
        if (fail) throw new InvalidOperationException("test failure");
        return new CheckResult(Name);
    }

    static void Main(string[] args)
    {
        var ctx = new AuditContext(new AuditOptions { OutputDirectory = args[0] }, TextWriter.Null);
        var results = new AuditRunner(new IHealthCheck[] { new EngineTests(true), new EngineTests(false) }).Run(ctx);
        if (!results[0].Aborted || results[1].Aborted || results[1].Name != "healthy")
            throw new Exception("Aborted check isolation");
        if (!JsonReport.Build(results, ctx, 0, "").Contains("\"aborted\":true"))
            throw new Exception("Missing aborted flag");
        var first = ReportWriter.Write(results, ctx);
        var second = ReportWriter.Write(results, ctx);
        if (first == second || !File.Exists(second) || !File.ReadAllText(first).Contains("ABORTED"))
            throw new Exception("Report collision or missing status");
        for (int i = 0; i < 20; i++) results[1].Add(Severity.Critical, "test", "");
        if (JsonReport.Health(results) != 0) throw new Exception("Score floor");
        Console.WriteLine("PASS isolation, aborted JSON, Markdown collision, score floor");
    }
}
