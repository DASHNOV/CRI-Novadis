using Microsoft.EntityFrameworkCore;
using NovadisApi.Data;
using NovadisApi.Models;
using NovadisApi.Models.DTOs;
using NovadisApi.Services.Geocoding;

namespace NovadisApi.Services.Stats;

public sealed class GlobalStatsService : IGlobalStatsService
{
    private static readonly string[] MonthNames =
        { "", "Jan", "Fév", "Mar", "Avr", "Mai", "Juin", "Juil", "Août", "Sep", "Oct", "Nov", "Déc" };

    private readonly NovadisDbContext _context;

    public GlobalStatsService(NovadisDbContext context)
    {
        _context = context;
    }

    public async Task<GlobalStatsDto> GetGlobalStatsAsync(StatsFilter filter, CancellationToken ct = default)
    {
        var baseQuery = filter.Apply(_context.CRIForms);

        // Résultat : services seulement (Terminée / À suivre), projets exclus.
        var services = baseQuery.Where(c => c.InterventionType == "Service");

        var total = await baseQuery.CountAsync(ct);
        var stats = new GlobalStatsDto
        {
            TotalInterventions = total,
            TotalCeMois = total,
            TotalSignes = await baseQuery.CountAsync(c => c.ClientSignature != null, ct),
            TotalEnAttente = await baseQuery.CountAsync(c => c.ClientSignature == null, ct),
            TechniciensActifs = await baseQuery.Select(c => c.TechnicianId).Distinct().CountAsync(ct),
            DureeMoyenneMinutes = await baseQuery
                .Where(c => c.DureeMinutes != null && c.DureeMinutes > 0)
                .AverageAsync(c => (double?)c.DureeMinutes, ct),
            TotalProjets = await baseQuery.CountAsync(c => c.InterventionType == "Project", ct),
            TotalServices = await services.CountAsync(ct),
            TotalResolu = await services.CountAsync(c => c.ResolutionStatus == CriStatuses.Terminee, ct),
            TotalNonResolu = await services.CountAsync(
                c => c.ResolutionStatus != null && c.ResolutionStatus != CriStatuses.Terminee, ct),
            TotalRecurrenceRequise = await baseQuery.CountAsync(c => c.AdditionalInterventionRequired == true, ct)
        };

        var villeStats = await baseQuery
            .Where(c => c.Ville != null)
            .GroupBy(c => c.Ville!)
            .Select(g => new { Ville = g.Key, Count = g.Count() })
            .OrderByDescending(g => g.Count)
            .Take(10)
            .ToListAsync(ct);
        stats.RepartitionParVille = villeStats.ToDictionary(v => v.Ville, v => v.Count);

        // Tendances : mêmes chiffres clés sur la période précédente de même durée.
        if (filter.Previous() is { } previous)
        {
            var previousQuery = previous.Apply(_context.CRIForms);
            stats.PeriodePrecedente = new PeriodComparisonDto
            {
                TotalInterventions = await previousQuery.CountAsync(ct),
                TotalResolu = await previousQuery.CountAsync(
                    c => c.InterventionType == "Service" && c.ResolutionStatus == CriStatuses.Terminee, ct),
                DureeMoyenneMinutes = await previousQuery
                    .Where(c => c.DureeMinutes != null && c.DureeMinutes > 0)
                    .AverageAsync(c => (double?)c.DureeMinutes, ct),
                TotalRecurrenceRequise = await previousQuery.CountAsync(c => c.AdditionalInterventionRequired == true, ct),
            };
        }

        return stats;
    }

    public async Task<IReadOnlyList<CRIWithTechnicianDto>> GetAllCRIsWithTechnicianAsync(
        Guid? technicienId, string filter, string? searchId, CancellationToken ct = default)
    {
        // Projection : les Include étaient ignorés, et la jointure suit les navigations du Select.
        var query = _context.CRIForms.AsNoTracking();

        if (technicienId.HasValue)
            query = query.Where(c => c.TechnicianId == technicienId.Value);

        if (!string.IsNullOrWhiteSpace(searchId) && Guid.TryParse(searchId, out var searchGuid))
            query = query.Where(c => c.Id == searchGuid);

        query = filter.ToLower() switch
        {
            "signed" => query.Where(c => c.ClientSignature != null),
            "pending" => query.Where(c => c.ClientSignature == null),
            _ => query
        };

        return await query
            .OrderByDescending(c => c.CreatedAt)
            .Select(c => new CRIWithTechnicianDto
            {
                Id = c.Id,
                TechnicianId = c.TechnicianId,
                InterventionType = c.InterventionType,
                Category = c.Category,
                InterventionDate = c.InterventionDate,
                ClientName = c.ClientName,
                ClientAddress = c.ClientAddress,
                ClientSite = c.ClientSite,
                ClientPhone = c.ClientPhone,
                ClientEmail = c.ClientEmail,
                WorkDescription = c.WorkDescription,
                MaterialsUsed = c.MaterialsUsed,
                Duration = c.Duration,
                Status = c.Status,
                ClientSignature = c.ClientSignature,
                CreatedAt = c.CreatedAt,
                UpdatedAt = c.UpdatedAt,
                SubmittedAt = c.SubmittedAt,
                HeureDebut = c.HeureDebut,
                HeureFin = c.HeureFin,
                DureeMinutes = c.DureeMinutes,
                Ville = c.Ville,
                CodePostal = c.CodePostal,
                Pays = c.Pays,
                ClientContact = c.ClientContact,
                TicketNumber = c.TicketNumber,
                ResolutionStatus = c.ResolutionStatus,
                AdditionalInterventionRequired = c.AdditionalInterventionRequired,
                ProjectName = c.ProjectName,
                ProjectNumber = c.ProjectNumber,
                ProjectPhase = c.ProjectPhase,
                ProjectStatus = c.ProjectStatus,
                SiteID = c.SiteID,
                SiteNom = c.Site != null ? c.Site.NomDuSite : null,
                ClientID = c.ClientID,
                ClientRaisonSociale = c.Client != null ? c.Client.RaisonSociale : null,
                TechnicianFirstName = c.Technician != null ? c.Technician.FirstName ?? "" : "",
                TechnicianLastName = c.Technician != null ? c.Technician.LastName ?? "" : "",
                TechnicianEmail = c.Technician != null ? c.Technician.Email : ""
            })
            .ToListAsync(ct);
    }

    public async Task<IReadOnlyList<TechnicianActivityDto>> GetTechnicianActivityAsync(CancellationToken ct = default)
    {
        var now = DateTime.UtcNow;
        var sevenDaysAgo = now.AddDays(-7);
        var thirtyDaysAgo = now.AddDays(-30);

        return await _context.Users
            .Where(u => u.IsActive && (u.Role == "Technician" || u.Role == "Technicien" || u.Role == "Admin"))
            .Select(u => new TechnicianActivityDto
            {
                Id = u.Id,
                FirstName = u.FirstName ?? "",
                LastName = u.LastName ?? "",
                NbCriTotal = u.CRIForms.Count,
                NbCri7j = u.CRIForms.Count(c => c.CreatedAt >= sevenDaysAgo),
                NbCri30j = u.CRIForms.Count(c => c.CreatedAt >= thirtyDaysAgo)
            })
            .OrderByDescending(a => a.NbCri30j)
            .ToListAsync(ct);
    }

    public async Task<IReadOnlyList<DailyActivityDto>> GetActivityChartDataAsync(CancellationToken ct = default)
    {
        var sevenDaysAgo = DateTime.UtcNow.AddDays(-7);

        return await _context.CRIForms
            .Where(c => c.CreatedAt >= sevenDaysAgo)
            .GroupBy(c => c.CreatedAt.Date)
            .Select(g => new DailyActivityDto { Jour = g.Key, Nb = g.Count() })
            .OrderBy(d => d.Jour)
            .ToListAsync(ct);
    }

    public async Task<IReadOnlyList<UserDto>> GetTechniciansAsync(CancellationToken ct = default)
    {
        // Liste des auteurs de CRI (filtre des dashboards) : pas les superviseurs.
        return await _context.Users
            .Where(u => u.IsActive && u.Role != RoleNames.Supervisor)
            .OrderBy(u => u.LastName)
            .ThenBy(u => u.FirstName)
            .Select(u => new UserDto
            {
                Id = u.Id,
                Email = u.Email,
                FirstName = u.FirstName ?? "",
                LastName = u.LastName ?? "",
                Role = UserRoleExtensions.Normalize(u.Role),
                IsActive = u.IsActive,
                LastLoginAt = u.LastLoginAt
            })
            .ToListAsync(ct);
    }

    public async Task<IReadOnlyList<SiteStatsDto>> GetStatsBySiteAsync(StatsFilter filter, CancellationToken ct = default)
    {
        var baseQuery = filter.Apply(_context.CRIForms);

        var criList = await baseQuery
            .Include(c => c.Site)
            .Where(c => c.ClientSite != null && c.ClientSite != "")
            .Select(c => new
            {
                c.SiteID,
                SiteNom = c.Site != null ? c.Site.NomDuSite : c.ClientSite!,
                SiteVille = c.Site != null ? c.Site.Ville : c.Ville,
                Latitude = c.Site != null ? c.Site.Latitude : null,
                Longitude = c.Site != null ? c.Site.Longitude : null,
                GeocodagePrecision = c.Site != null ? c.Site.GeocodagePrecision : null,
                c.ClientAddress,
                c.CodePostal,
                c.Ville,
                ClientNom = c.Client != null ? c.Client.RaisonSociale : c.ClientName,
                c.InterventionType,
                c.Category,
                c.DureeMinutes,
                c.ResolutionStatus,
                c.AdditionalInterventionRequired,
                c.TechnicianId,
                c.InterventionDate
            })
            .ToListAsync(ct);

        var displayNames = SiteNames.DisplayNames(criList.Select(c => c.SiteNom));

        // Repli carte : sites sans coordonnées du référentiel → adresse du CRI le plus
        // récent, lue dans le cache (rempli par POST /api/sites/geocode).
        var fallbackKeys = criList
            .GroupBy(c => SiteNames.Key(c.SiteNom))
            .Where(g => g.All(c => c.Latitude == null))
            .ToDictionary(
                g => g.Key,
                g => g.OrderByDescending(c => c.InterventionDate)
                    .Select(c => AddressKey.From(c.ClientAddress, c.CodePostal, c.Ville))
                    .FirstOrDefault(k => k != null));
        var wanted = fallbackKeys.Values.OfType<string>().Distinct().ToList();
        var cache = wanted.Count == 0
            ? new Dictionary<string, AdresseGeocodee>()
            : await _context.AdressesGeocodees
                .Where(a => wanted.Contains(a.Cle) && a.Latitude != null)
                .ToDictionaryAsync(a => a.Cle, ct);

        return criList
            .GroupBy(c => SiteNames.Key(c.SiteNom))
            .Select(g =>
            {
                var total = g.Count();
                var resolu = g.Count(c => c.InterventionType == "Service" && c.ResolutionStatus == CriStatuses.Terminee);
                var nonResolu = g.Count(c => c.InterventionType == "Service"
                    && c.ResolutionStatus != null && c.ResolutionStatus != CriStatuses.Terminee);
                var recurrence = g.Count(c => c.AdditionalInterventionRequired == true);

                var topCategorie = g
                    .Where(c => !string.IsNullOrEmpty(c.Category))
                    .GroupBy(c => c.Category)
                    .OrderByDescending(cg => cg.Count())
                    .FirstOrDefault();

                var repartitionCat = g
                    .Where(c => !string.IsNullOrEmpty(c.Category))
                    .GroupBy(c => c.Category)
                    .ToDictionary(cg => cg.Key!, cg => cg.Count());

                var referentiel = g.FirstOrDefault(c => c.Latitude != null);
                AdresseGeocodee? fromCri = null;
                if (referentiel == null && fallbackKeys.GetValueOrDefault(g.Key) is { } addressKey)
                    cache.TryGetValue(addressKey, out fromCri);

                return new SiteStatsDto
                {
                    SiteID = g.FirstOrDefault(c => c.SiteID != null)?.SiteID,
                    SiteNom = displayNames[g.Key],
                    ClientNom = g.First().ClientNom,
                    Ville = g.First().SiteVille,
                    TotalInterventions = total,
                    DureeMoyenneMinutes = g.Where(c => c.DureeMinutes > 0)
                        .Select(c => (double?)c.DureeMinutes).DefaultIfEmpty().Average(),
                    TotalServices = g.Count(c => c.InterventionType == "Service"),
                    TotalProjets = g.Count(c => c.InterventionType == "Project"),
                    TotalResolu = resolu,
                    TotalNonResolu = nonResolu,
                    TotalRecurrenceRequise = recurrence,
                    TauxRecurrence = total > 0 ? Math.Round((double)recurrence / total * 100, 1) : 0,
                    TopCategorie = topCategorie?.Key,
                    TopCategorieCount = topCategorie?.Count() ?? 0,
                    DerniereIntervention = g.Max(c => c.InterventionDate),
                    TechniciensDistincts = g.Select(c => c.TechnicianId).Distinct().Count(),
                    RepartitionParCategorie = repartitionCat.Count > 0 ? repartitionCat : null,
                    // Le premier CRI rattaché au site normalisé porte ses coordonnées ;
                    // sinon l'adresse saisie dans le CRI.
                    Latitude = referentiel?.Latitude ?? fromCri?.Latitude,
                    Longitude = referentiel?.Longitude ?? fromCri?.Longitude,
                    GeocodagePrecision = referentiel?.GeocodagePrecision ?? fromCri?.Precision,
                    LocalisationSource = referentiel != null ? "referentiel" : fromCri != null ? "cri" : null,
                };
            })
            .OrderByDescending(s => s.TotalInterventions)
            .ToList();
    }

    public async Task<IReadOnlyList<TechnicianDetailedStatsDto>> GetStatsByTechnicianAsync(StatsFilter filter, CancellationToken ct = default)
    {
        var baseQuery = filter.Apply(_context.CRIForms);

        var criList = await baseQuery
            .Include(c => c.Technician)
            .Select(c => new
            {
                c.TechnicianId,
                TechPrenom = c.Technician != null ? c.Technician.FirstName ?? "" : "",
                TechNom = c.Technician != null ? c.Technician.LastName ?? "" : "",
                c.InterventionType,
                c.Category,
                c.DureeMinutes,
                c.ResolutionStatus,
                c.AdditionalInterventionRequired,
                SiteNom = c.ClientSite ?? "",
                ClientNom = c.ClientName ?? "",
                c.InterventionDate
            })
            .ToListAsync(ct);

        var siteNames = SiteNames.DisplayNames(criList.Select(c => c.SiteNom));

        return criList
            .GroupBy(c => c.TechnicianId)
            .Select(g =>
            {
                var total = g.Count();
                var resolu = g.Count(c => c.InterventionType == "Service" && c.ResolutionStatus == CriStatuses.Terminee);
                var nonResolu = g.Count(c => c.InterventionType == "Service"
                    && c.ResolutionStatus != null && c.ResolutionStatus != CriStatuses.Terminee);
                var recurrence = g.Count(c => c.AdditionalInterventionRequired == true);

                var durees = g.Where(c => c.DureeMinutes > 0).Select(c => c.DureeMinutes ?? 0).ToList();
                var totalHeures = durees.Sum() / 60.0;

                var topSites = g
                    .Where(c => !string.IsNullOrWhiteSpace(c.SiteNom))
                    .GroupBy(c => SiteNames.Key(c.SiteNom))
                    .OrderByDescending(sg => sg.Count())
                    .Take(5)
                    .Select(sg => siteNames[sg.Key])
                    .ToList();

                var repartitionType = new Dictionary<string, int>();
                var services = g.Count(c => c.InterventionType == "Service");
                var projets = g.Count(c => c.InterventionType == "Project");
                if (services > 0) repartitionType["Service"] = services;
                if (projets > 0) repartitionType["Projet"] = projets;

                var categories = g
                    .Where(c => !string.IsNullOrEmpty(c.Category))
                    .GroupBy(c => c.Category)
                    .ToDictionary(cg => cg.Key!, cg => cg.Count());
                foreach (var cat in categories)
                    repartitionType[cat.Key] = cat.Value;

                var first = g.First();
                return new TechnicianDetailedStatsDto
                {
                    Id = g.Key,
                    Prenom = first.TechPrenom,
                    Nom = first.TechNom,
                    TotalInterventions = total,
                    SitesDistincts = g.Where(c => !string.IsNullOrWhiteSpace(c.SiteNom))
                        .Select(c => SiteNames.Key(c.SiteNom)).Distinct().Count(),
                    ClientsDistincts = g.Where(c => !string.IsNullOrEmpty(c.ClientNom)).Select(c => c.ClientNom).Distinct().Count(),
                    DureeMoyenneMinutes = durees.Count > 0 ? Math.Round(durees.Average(), 1) : null,
                    TotalHeures = Math.Round(totalHeures, 1),
                    TotalServices = services,
                    TotalProjets = projets,
                    TotalResolu = resolu,
                    TotalNonResolu = nonResolu,
                    TotalRecurrenceRequise = recurrence,
                    DerniereIntervention = g.Max(c => c.InterventionDate),
                    TopSites = topSites,
                    RepartitionParType = repartitionType.Count > 0 ? repartitionType : null
                };
            })
            .OrderByDescending(t => t.TotalInterventions)
            .ToList();
    }

    public async Task<DistributionStatsDto> GetDistributionStatsAsync(StatsFilter filter, CancellationToken ct = default)
    {
        var baseQuery = filter.Apply(_context.CRIForms);

        var criList = await baseQuery
            .Include(c => c.Technician)
            .Select(c => new
            {
                SiteNom = c.ClientSite != null && c.ClientSite.Trim() != "" ? c.ClientSite : "(non renseigné)",
                c.Category,
                c.InterventionType,
                c.ResolutionStatus,
                c.DureeMinutes,
                c.Ville,
                TechNom = c.Technician != null
                    ? (c.Technician.FirstName ?? "") + " " + (c.Technician.LastName ?? "")
                    : "Inconnu",
                c.InterventionDate
            })
            .ToListAsync(ct);

        // Sites regroupés comme dans les stats par site (casse, espaces).
        var names = SiteNames.DisplayNames(criList.Select(c => c.SiteNom));
        criList = criList
            .Select(c => c with { SiteNom = names.GetValueOrDefault(SiteNames.Key(c.SiteNom), c.SiteNom) })
            .ToList();

        var result = new DistributionStatsDto
        {
            CategorieParSite = criList
                .Where(c => !string.IsNullOrEmpty(c.Category) && c.SiteNom != "(non renseigné)")
                .GroupBy(c => new { c.SiteNom, c.Category })
                .Select(g => new CrossTabEntry
                {
                    Ligne = g.Key.SiteNom,
                    Colonne = g.Key.Category!,
                    Valeur = g.Count()
                })
                .OrderByDescending(e => e.Valeur)
                .Take(100)
                .ToList(),

            TechnicienParSite = criList
                .Where(c => c.SiteNom != "(non renseigné)")
                .GroupBy(c => new { c.SiteNom, c.TechNom })
                .Select(g => new CrossTabEntry
                {
                    Ligne = g.Key.SiteNom,
                    Colonne = g.Key.TechNom,
                    Valeur = g.Count()
                })
                .OrderByDescending(e => e.Valeur)
                .Take(100)
                .ToList(),

            EvolutionMensuelle = criList
                .GroupBy(c => new { c.InterventionDate.Year, c.InterventionDate.Month })
                .Select(g => new EvolutionMensuelleEntry
                {
                    Annee = g.Key.Year,
                    Mois = g.Key.Month,
                    Label = $"{MonthNames[g.Key.Month]} {g.Key.Year}",
                    TotalInterventions = g.Count(),
                    Services = g.Count(c => c.InterventionType == "Service"),
                    Projets = g.Count(c => c.InterventionType == "Project"),
                    Resolu = g.Count(c => c.InterventionType == "Service" && c.ResolutionStatus == CriStatuses.Terminee),
                    DureeMoyenneMinutes = g.Where(c => c.DureeMinutes > 0)
                        .Select(c => (double?)c.DureeMinutes).DefaultIfEmpty().Average()
                })
                .OrderBy(e => e.Annee).ThenBy(e => e.Mois)
                .ToList(),

            RepartitionParVille = criList
                .Where(c => !string.IsNullOrEmpty(c.Ville))
                .GroupBy(c => c.Ville!)
                .ToDictionary(g => g.Key, g => g.Count())
                .OrderByDescending(kv => kv.Value)
                .Take(20)
                .ToDictionary(kv => kv.Key, kv => kv.Value),

            RepartitionParCategorie = criList
                .Where(c => !string.IsNullOrEmpty(c.Category))
                .GroupBy(c => c.Category!)
                .ToDictionary(g => g.Key, g => g.Count())
                .OrderByDescending(kv => kv.Value)
                .ToDictionary(kv => kv.Key, kv => kv.Value)
        };

        return result;
    }

    /// <summary>Une courbe couvre au moins une semaine : un seul point (« Jour ») ne montre rien.</summary>
    private const int MinEvolutionDays = 7;

    public async Task<EvolutionDto> GetEvolutionAsync(StatsFilter filter, CancellationToken ct = default)
    {
        var end = filter.EffectiveTo();
        var start = filter.From;
        if (start is null)
        {
            // Sans période : depuis la première intervention du périmètre.
            var first = await filter.Apply(_context.CRIForms).MinAsync(c => (DateTime?)c.InterventionDate, ct);
            if (first is null) return new EvolutionDto();
            start = first.Value.Date;
        }
        if ((end - start.Value).TotalDays < MinEvolutionDays)
            start = end.AddDays(-MinEvolutionDays);

        var granularity = GranularityFor(end - start.Value);
        var rows = await (filter with { From = start, To = end }).Apply(_context.CRIForms)
            .Select(c => new { c.InterventionDate, c.InterventionType, c.ResolutionStatus })
            .ToListAsync(ct);
        var byBucket = rows.ToLookup(r => BucketStart(r.InterventionDate, granularity));

        var points = new List<EvolutionPointDto>();
        for (var bucket = BucketStart(start.Value, granularity); bucket < end; bucket = NextBucket(bucket, granularity))
        {
            var inBucket = byBucket[bucket].ToList();
            points.Add(new EvolutionPointDto
            {
                Debut = bucket,
                Label = granularity == "month"
                    ? $"{MonthNames[bucket.Month]} {bucket.Year % 100:00}"
                    : $"{bucket.Day:00}/{bucket.Month:00}",
                Total = inBucket.Count,
                Services = inBucket.Count(r => r.InterventionType == "Service"),
                Projets = inBucket.Count(r => r.InterventionType == "Project"),
                Resolu = inBucket.Count(r => r.InterventionType == "Service" && r.ResolutionStatus == CriStatuses.Terminee),
            });
        }

        return new EvolutionDto { Granularity = granularity, Points = points };
    }

    /// <summary>Jour jusqu'à un mois, semaine jusqu'à un trimestre, mois au-delà.</summary>
    internal static string GranularityFor(TimeSpan span) => span.TotalDays switch
    {
        <= 31 => "day",
        <= 92 => "week",
        _ => "month",
    };

    private static DateTime BucketStart(DateTime date, string granularity) => granularity switch
    {
        "week" => date.Date.AddDays(-(((int)date.DayOfWeek + 6) % 7)),   // lundi
        "month" => new DateTime(date.Year, date.Month, 1),
        _ => date.Date,
    };

    private static DateTime NextBucket(DateTime bucket, string granularity) => granularity switch
    {
        "week" => bucket.AddDays(7),
        "month" => bucket.AddMonths(1),
        _ => bucket.AddDays(1),
    };

    public async Task<IReadOnlyList<RecentInterventionDto>> GetRecentInterventionsAsync(
        StatsFilter filter, int limit, CancellationToken ct = default)
    {
        return await ToRecent(filter.Apply(_context.CRIForms.AsNoTracking())
                .OrderByDescending(c => c.InterventionDate)
                .ThenByDescending(c => c.CreatedAt)
                .Take(Math.Clamp(limit, 1, 100)))
            .ToListAsync(ct);
    }

    public const double RecurrenceAlertThreshold = 20;
    public const int RecurrenceAlertMinInterventions = 3;

    public async Task<DashboardAlertsDto> GetAlertsAsync(
        StatsFilter filter, int staleDays, CancellationToken ct = default)
    {
        staleDays = Math.Clamp(staleDays, 1, 365);
        var staleBefore = DateTime.UtcNow.Date.AddDays(-staleDays + 1);   // intervention ≥ staleDays jours

        var sites = await GetStatsBySiteAsync(filter, ct);
        var unresolved = filter.Apply(_context.CRIForms.AsNoTracking())
            .Where(c => c.InterventionType == "Service"
                && c.ResolutionStatus != null && c.ResolutionStatus != CriStatuses.Terminee
                && c.InterventionDate < staleBefore);
        var escalated = filter.Apply(_context.CRIForms.AsNoTracking())
            .Where(c => c.InterventionType == "Service" && CriStatuses.Escalades.Contains(c.ResolutionStatus!));

        return new DashboardAlertsDto
        {
            SeuilRecurrence = RecurrenceAlertThreshold,
            MinInterventionsSite = RecurrenceAlertMinInterventions,
            JoursSansResolution = staleDays,
            SitesRecurrence = sites
                .Where(s => s.TotalInterventions >= RecurrenceAlertMinInterventions
                    && s.TauxRecurrence > RecurrenceAlertThreshold)
                .OrderByDescending(s => s.TauxRecurrence)
                .ThenByDescending(s => s.TotalInterventions)
                .Select(s => new SiteAlertDto
                {
                    SiteNom = s.SiteNom,
                    ClientNom = s.ClientNom,
                    TotalInterventions = s.TotalInterventions,
                    TotalRecurrenceRequise = s.TotalRecurrenceRequise,
                    TauxRecurrence = s.TauxRecurrence,
                })
                .ToList(),
            CriNonResolusTotal = await unresolved.CountAsync(ct),
            CriNonResolus = await ToRecent(unresolved
                    .OrderBy(c => c.InterventionDate)
                    .Take(DashboardAlertsDto.MaxItems))
                .ToListAsync(ct),
            EscaladesTotal = await escalated.CountAsync(ct),
            Escalades = await ToRecent(escalated
                    .OrderByDescending(c => c.InterventionDate)
                    .Take(DashboardAlertsDto.MaxItems))
                .ToListAsync(ct),
        };
    }

    private static IQueryable<RecentInterventionDto> ToRecent(IQueryable<CRIForm> query)
    {
        return query
            .Select(c => new RecentInterventionDto
            {
                Id = c.Id,
                InterventionType = c.InterventionType,
                Category = c.Category,
                InterventionDate = c.InterventionDate,
                TechnicianId = c.TechnicianId,
                TechnicienNom = c.Technician != null
                    ? ((c.Technician.FirstName ?? "") + " " + (c.Technician.LastName ?? "")).Trim()
                    : "",
                SiteNom = c.Site != null ? c.Site.NomDuSite : c.ClientSite,
                ClientNom = c.Client != null ? c.Client.RaisonSociale : c.ClientName,
                ResolutionStatus = c.ResolutionStatus,
                ProjectStatus = c.ProjectStatus,
                DureeMinutes = c.DureeMinutes,
            });
    }
}
