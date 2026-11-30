using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using ClosedXML.Excel;
using FluentAssertions;
using Microsoft.Extensions.DependencyInjection;
using NovadisApi.Data;
using NovadisApi.Models;
using NovadisApi.Services;
using NovadisApi.Services.Export;
using NovadisApi.Services.Stats;

namespace NovadisApi.Tests.Integration;

/// <summary>
/// États du CRI papier : normalisation à l'enregistrement (anciens et nouveaux
/// clients), résumé de site, export Excel. Voir <see cref="CriStatuses"/>.
/// </summary>
public class CriStatusesTests : IClassFixture<NovadisWebApplicationFactory>
{
    private readonly NovadisWebApplicationFactory _factory;
    private readonly Guid _userId = Guid.NewGuid();

    public CriStatusesTests(NovadisWebApplicationFactory factory)
    {
        _factory = factory;
    }

    private HttpClient Client() => TestAuthHelper.CreateAuthenticatedClient(_factory.CreateClient(), _userId);

    private static object Body(Guid id, string type, object data, string status = "Submitted") => new
    {
        id,
        interventionType = type,
        category = type == "Service" ? "Depannage" : "Installation",
        interventionDate = "2026-11-17T09:00:00.000",
        clientName = "Client états",
        status,
        data = JsonSerializer.Serialize(data),
    };

    private static object ServiceData(string? resolutionStatus, object? aSuivre) => new
    {
        interventionDate = "2026-11-17T09:00:00.000",
        resolutionStatus,
        additionalInterventionRequired = aSuivre,
    };

    private async Task<CRIForm> SavedAsync(Guid id)
    {
        using var scope = _factory.Services.CreateScope();
        return (await scope.ServiceProvider.GetRequiredService<NovadisDbContext>().CRIForms.FindAsync(id))!;
    }

    private async Task SeedAsync(params CRIForm[] cris)
    {
        using var scope = _factory.Services.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<NovadisDbContext>();
        db.CRIForms.AddRange(cris);
        await db.SaveChangesAsync();
    }

    // ─── Ancien APK + nouvelle API, et nouvelle app ──────────────────────────

    [Theory]
    // Ancien client : « nonResolu » par défaut, seule la case « À suivre » se coche.
    [InlineData("nonResolu", false, "resolu")]
    [InlineData("nonResolu", true, "aSuivre")]
    // Anciennes valeurs, case cochée.
    [InlineData("resolu", true, "aSuivre")]
    [InlineData("partiellementResolu", true, "aSuivre")]
    [InlineData("enAttentePieces", true, "pieceARemplacer")]
    [InlineData("escaladeNiveau2", true, "escaladeConstructeur")]
    // Anciennes valeurs choisies à la main, case jamais cochée : sens conservé.
    [InlineData("partiellementResolu", false, "aSuivre")]
    [InlineData("enAttentePieces", false, "pieceARemplacer")]
    [InlineData("escaladeNiveau2", false, "escaladeConstructeur")]
    // Nouveau client.
    [InlineData("resolu", false, "resolu")]
    [InlineData("aSuivre", true, "aSuivre")]
    [InlineData("pieceARemplacer", true, "pieceARemplacer")]
    [InlineData("escaladeConstructeur", true, "escaladeConstructeur")]
    [InlineData("interventionAPlanifier", true, "interventionAPlanifier")]
    [InlineData("attenteClient", true, "attenteClient")]
    [InlineData("attenteClient", false, "resolu")]
    // Valeur inconnue : la case décide, rien ne plante.
    [InlineData("valeurInconnue", true, "aSuivre")]
    [InlineData("valeurInconnue", false, "resolu")]
    public async Task Service_IsNormalizedOnPaperBoxes(string sent, bool aSuivre, string expected)
    {
        var id = Guid.NewGuid();
        var response = await Client().PostAsJsonAsync("/api/cri", Body(id, "Service", ServiceData(sent, aSuivre)));

        response.StatusCode.Should().Be(HttpStatusCode.Created);
        var saved = await SavedAsync(id);
        saved.ResolutionStatus.Should().Be(expected);
        saved.AdditionalInterventionRequired.Should().Be(expected != "resolu");   // jamais contradictoires
        saved.ResolutionStatus!.Length.Should().BeLessThanOrEqualTo(30);   // varchar(30)
    }

    [Theory]
    [InlineData("nonResolu", "aSuivre")]
    [InlineData("resolu", "resolu")]
    [InlineData("enAttentePieces", "pieceARemplacer")]
    public async Task Service_WithoutBoxInJson_FollowsStatus(string sent, string expected)
    {
        var id = Guid.NewGuid();
        await Client().PostAsJsonAsync("/api/cri", Body(id, "Service", new { resolutionStatus = sent }));
        var saved = await SavedAsync(id);
        saved.ResolutionStatus.Should().Be(expected);
        saved.AdditionalInterventionRequired.Should().Be(expected != "resolu");
    }

    [Theory]
    [InlineData(1, "aSuivre")]
    [InlineData(0, "resolu")]
    public async Task Service_BoxSentAsNumber_IsRead(int box, string expected)
    {
        var id = Guid.NewGuid();
        await Client().PostAsJsonAsync("/api/cri", Body(id, "Service", ServiceData("nonResolu", box)));
        (await SavedAsync(id)).ResolutionStatus.Should().Be(expected);
    }

    [Fact]
    public async Task Service_WithoutResultFields_StaysNull()
    {
        var id = Guid.NewGuid();
        await Client().PostAsJsonAsync("/api/cri", Body(id, "Service", new { ville = "Lille" }));
        (await SavedAsync(id)).ResolutionStatus.Should().BeNull();
    }

    [Fact]
    public async Task OldClient_UnticksThenTicksBox_StatusFollows()
    {
        var id = Guid.NewGuid();
        var client = Client();
        await client.PostAsJsonAsync("/api/cri", Body(id, "Service", ServiceData("pieceARemplacer", true), "Draft"));
        (await SavedAsync(id)).ResolutionStatus.Should().Be("pieceARemplacer");

        // L'ancienne app ne connaît pas le motif : elle relit « nonResolu ».
        await client.PutAsJsonAsync($"/api/cri/{id}", Body(id, "Service", ServiceData("nonResolu", false), "Draft"));
        (await SavedAsync(id)).ResolutionStatus.Should().Be("resolu");

        await client.PutAsJsonAsync($"/api/cri/{id}", Body(id, "Service", ServiceData("nonResolu", true)));
        (await SavedAsync(id)).ResolutionStatus.Should().Be("aSuivre");
    }

    // ─── CRI existant rouvert puis réenregistré ──────────────────────────────

    [Theory]
    [InlineData("2026-04-26", "aSuivre")]   // résultat choisi dans l'ancien formulaire
    [InlineData("2026-04-27", "resolu")]    // valeur par défaut, plus rien à choisir
    public async Task NonResoluWithoutBox_KeepsItsMeaning_DependingOnCreationDate(string createdAt, string expected)
    {
        var id = Guid.NewGuid();
        await SeedAsync(new CRIForm
        {
            Id = id, TechnicianId = _userId, InterventionType = "Service", Category = "Depannage",
            InterventionDate = new DateTime(2026, 4, 20), ClientName = "Client", Status = "Submitted",
            ResolutionStatus = "nonResolu", AdditionalInterventionRequired = false, Data = "{}",
            CreatedAt = DateTime.SpecifyKind(DateTime.Parse(createdAt), DateTimeKind.Utc),
        });

        var response = await Client().PutAsJsonAsync($"/api/cri/{id}", Body(id, "Service", ServiceData("nonResolu", false)));

        response.StatusCode.Should().Be(HttpStatusCode.OK);
        (await SavedAsync(id)).ResolutionStatus.Should().Be(expected);

        // Nouvel envoi identique (reprise de synchro) : même résultat.
        await Client().PutAsJsonAsync($"/api/cri/{id}", Body(id, "Service", ServiceData("nonResolu", false)));
        (await SavedAsync(id)).ResolutionStatus.Should().Be(expected);
    }

    [Fact]
    public async Task SavedWithoutBoxInJson_KeepsStoredBox()
    {
        var id = Guid.NewGuid();
        await Client().PostAsJsonAsync("/api/cri", Body(id, "Service", ServiceData("aSuivre", true)));
        await Client().PutAsJsonAsync($"/api/cri/{id}", Body(id, "Service", new { resolutionStatus = "nonResolu" }));
        (await SavedAsync(id)).ResolutionStatus.Should().Be("aSuivre");
    }

    // ─── Projets ─────────────────────────────────────────────────────────────

    [Theory]
    [InlineData("termine", "termine")]
    [InlineData("enCours", "enCours")]
    [InlineData("suspendu", "enCours")]
    [InlineData("enAttenteValidation", "enCours")]
    [InlineData(null, null)]
    public async Task Project_IsNormalized_AndHasNoServiceResult(string? sent, string? expected)
    {
        var id = Guid.NewGuid();
        await Client().PostAsJsonAsync("/api/cri",
            Body(id, "Project", new { projectStatus = sent, additionalInterventionRequired = false }));

        var saved = await SavedAsync(id);
        saved.ProjectStatus.Should().Be(expected);
        saved.ResolutionStatus.Should().BeNull();   // jamais compté comme service terminé
    }

    // ─── Libellés ────────────────────────────────────────────────────────────

    [Theory]
    [InlineData("resolu", null, "Terminée")]
    [InlineData("aSuivre", null, "À suivre")]
    [InlineData("nonResolu", null, "À suivre")]
    [InlineData("partiellementResolu", null, "À suivre")]
    [InlineData("enAttentePieces", null, "À suivre (pièce à remplacer)")]
    [InlineData("escaladeNiveau2", null, "À suivre (escalade constructeur / éditeur)")]
    [InlineData("interventionAPlanifier", null, "À suivre (intervention à planifier)")]
    [InlineData("attenteClient", null, "À suivre (attente client)")]
    [InlineData(null, "termine", "Terminé")]
    [InlineData(null, "suspendu", "En cours")]
    [InlineData(null, null, "-")]
    public void Label_MatchesPaper(string? resolution, string? project, string expected) =>
        CriStatuses.Label(resolution, project).Should().Be(expected);

    // ─── Résumé de site ──────────────────────────────────────────────────────

    private CRIForm Cri(string site, int daysAgo, string type = "Service", string? resolution = null,
        string? project = null, string status = "Submitted") => new()
    {
        Id = Guid.NewGuid(), TechnicianId = _userId, InterventionType = type, Category = "Depannage",
        InterventionDate = DateTime.UtcNow.Date.AddDays(-daysAgo), ClientName = "Client", ClientSite = site,
        ResolutionStatus = resolution, ProjectStatus = project, Status = status, DureeMinutes = 60,
        // JSON d'une ancienne app : les colonnes normalisées doivent primer.
        Data = "{\"resolutionStatus\":\"nonResolu\",\"technicianName\":\"Test\"}", CreatedAt = DateTime.UtcNow,
    };

    [Fact]
    public async Task SiteSummary_ReadsNormalizedColumns_ServicesOnly_DraftsExcluded()
    {
        var site = $"Site-{Guid.NewGuid():N}";
        await SeedAsync(
            Cri(site, 0, resolution: "resolu", status: "Draft"),   // brouillon : pas une visite
            Cri(site, 1, resolution: "resolu"),
            Cri(site, 2, resolution: "pieceARemplacer"),
            Cri(site, 3, type: "Project", project: "suspendu"),    // un projet ne pèse pas sur la tendance
            Cri(site, 120, resolution: "resolu"),
            Cri(site, 121, resolution: "resolu"));

        using var scope = _factory.Services.CreateScope();
        var summary = await scope.ServiceProvider.GetRequiredService<ISiteSummaryService>().GetSummaryAsync(site);

        summary.LastVisitStatus.Should().Be("Terminée");
        summary.Timeline.Select(t => t.Status).Should()
            .Equal("Terminée", "À suivre (pièce à remplacer)", "En cours");
        summary.RecurrenceLast6Months.Should().Be(5);
        summary.ResolutionTrend.Should().Be("Dégradation");        // 50 % contre 100 %
    }

    // ─── Export Excel ────────────────────────────────────────────────────────

    [Fact]
    public async Task Xlsx_ResolutionRate_IsFinishedServicesOverServices()
    {
        var tech = Guid.NewGuid();
        await TestDataSeeder.SeedUserAsync(_factory, tech, $"xlsx-{tech:N}@novadis.fr");
        CRIForm Row(string site, string type, string? resolution, string? project = null, string status = "Submitted")
        {
            var cri = Cri(site, 0, type, resolution, project, status);
            cri.TechnicianId = tech;
            cri.InterventionDate = new DateTime(2026, 6, 15, 0, 0, 0, DateTimeKind.Utc);
            return cri;
        }
        await SeedAsync(
            Row("SiteX", "Service", "resolu"),
            Row("SiteX", "Service", "aSuivre"),
            Row("SiteX", "Service", "escaladeNiveau2"),
            Row("SiteX", "Service", "resolu"),
            Row("SiteX", "Service", "resolu", status: "Draft"),
            Row("SiteY", "Project", "nonResolu", "termine"));          // résultat parasite : ignoré

        using var scope = _factory.Services.CreateScope();
        var (bytes, _) = await scope.ServiceProvider.GetRequiredService<IXlsxExportService>()
            .GeneratePeriodAsync(ExportPeriod.Month, new DateTime(2026, 6, 15), tech, allTechnicians: false);
        using var wb = new XLWorkbook(new MemoryStream(bytes));

        var kpi = wb.Worksheet("Résumé").RowsUsed()
            .First(r => r.Cell(1).GetString() == "Résolution services (%)");
        kpi.Cell(2).GetDouble().Should().Be(50);                   // 2 / 4 : brouillon et projet exclus

        var bySite = wb.Worksheet("Par site");
        IXLRow SiteRow(string name) => bySite.RowsUsed().First(r => r.Cell(1).GetString().Contains(name));
        SiteRow("SiteX").Cell(5).GetDouble().Should().Be(2);
        SiteRow("SiteX").Cell(6).GetDouble().Should().Be(50);
        SiteRow("SiteY").Cell(6).GetString().Should().Be("-");     // aucun service : pas de 0 % rouge
        SiteRow("TOTAL").Cell(6).GetDouble().Should().Be(50);

        wb.Worksheet("Interventions").CellsUsed().Select(c => c.GetString()).Should()
            .Contain(new[] { "Terminée", "À suivre", "À suivre (escalade constructeur / éditeur)", "Terminé" });
    }

    // ─── Statistiques : anciennes et nouvelles valeurs, brouillons ───────────

    [Fact]
    public async Task Stats_NewAndOldValues_AreCountedTheSameWay()
    {
        var tech = Guid.NewGuid();
        await TestDataSeeder.SeedUserAsync(_factory, tech, $"stats-{tech:N}@novadis.fr");
        CRIForm Row(string type, string? resolution, string status = "Submitted")
        {
            var cri = Cri("SiteStats", 20, type, resolution, status: status);
            cri.TechnicianId = tech;
            return cri;
        }
        await SeedAsync(
            Row("Service", "resolu"),
            Row("Service", "nonResolu"),             // base pas encore normalisée
            Row("Service", "attenteClient"),
            Row("Service", "escaladeConstructeur"),
            Row("Service", "escaladeNiveau2"),
            Row("Service", "aSuivre", "Draft"),
            Row("Project", null));

        using var scope = _factory.Services.CreateScope();
        var stats = scope.ServiceProvider.GetRequiredService<IGlobalStatsService>();
        var filter = StatsFilter.All with { TechnicianId = tech };

        var global = await stats.GetGlobalStatsAsync(filter);
        global.TotalInterventions.Should().Be(6);
        global.TotalServices.Should().Be(5);
        global.TotalResolu.Should().Be(1);
        global.TotalNonResolu.Should().Be(4);

        var alerts = await stats.GetAlertsAsync(filter, 14);
        alerts.CriNonResolusTotal.Should().Be(4);
        alerts.EscaladesTotal.Should().Be(2);

        var personal = await TestAuthHelper.CreateAuthenticatedClient(_factory.CreateClient(), tech)
            .GetFromJsonAsync<JsonElement>("/api/personal/stats");
        personal.GetProperty("data").GetProperty("totalResolu").GetInt32().Should().Be(1);
        personal.GetProperty("data").GetProperty("totalNonResolu").GetInt32().Should().Be(4);
    }
}
