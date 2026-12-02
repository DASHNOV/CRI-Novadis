using System.Runtime.CompilerServices;

namespace NovadisApi.Tests;

/// <summary>
/// Pose, avant tout test, les commutateurs que <c>Program.cs</c> pose au démarrage de l'API.
/// Npgsql lit <c>Npgsql.EnableLegacyTimestampBehavior</c> une seule fois, dans un champ
/// statique, au premier usage : le poser dans un test ne suffit pas si une autre classe,
/// exécutée en parallèle (ex. <c>StatsSqlTranslationTests</c>), a déjà chargé Npgsql.
/// Le modèle voyait alors des <c>timestamp with time zone</c> au lieu de <c>timestamp</c>
/// et <c>MigrationSnapshotTests</c> échouait au hasard de l'ordonnancement.
/// </summary>
internal static class TestAssemblyInitializer
{
#pragma warning disable CA2255 // Voulu : un initialiseur de module est le seul point antérieur à tout test.
    [ModuleInitializer]
#pragma warning restore CA2255
    internal static void Initialize()
    {
        AppContext.SetSwitch("Npgsql.EnableLegacyTimestampBehavior", true);
    }
}
