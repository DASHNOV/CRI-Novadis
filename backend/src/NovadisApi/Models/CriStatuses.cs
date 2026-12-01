namespace NovadisApi.Models;

/// <summary>
/// États d'un CRI, alignés sur le CRI papier.
/// <list type="bullet">
/// <item>Service : « Terminée » ou « À suivre » (case <see cref="CRIForm.AdditionalInterventionRequired"/>,
/// qui fait foi). Un « À suivre » peut porter un motif, stocké à la place de
/// <see cref="ASuivre"/> dans <see cref="CRIForm.ResolutionStatus"/>.</item>
/// <item>Projet : « En cours » ou « Terminé » (<see cref="CRIForm.ProjectStatus"/>).</item>
/// </list>
/// Valeurs historiques : <c>nonResolu</c>, <c>partiellementResolu</c> → À suivre ;
/// <c>enAttentePieces</c> → pièce à remplacer ; <c>escaladeNiveau2</c> → escalade
/// constructeur / éditeur ; projet <c>suspendu</c>, <c>enAttenteValidation</c> → en cours.
/// </summary>
public static class CriStatuses
{
    /// <summary>Terminée (nom historique conservé : valeur stockée).</summary>
    public const string Terminee = "resolu";
    public const string ASuivre = "aSuivre";
    public const string PieceARemplacer = "pieceARemplacer";
    public const string EscaladeConstructeur = "escaladeConstructeur";
    public const string InterventionAPlanifier = "interventionAPlanifier";
    public const string AttenteClient = "attenteClient";

    /// <summary>Motifs d'un « À suivre ».</summary>
    public static readonly string[] Motifs =
        { PieceARemplacer, EscaladeConstructeur, InterventionAPlanifier, AttenteClient };

    /// <summary>Escalades, y compris la valeur historique (base non normalisée).</summary>
    public static readonly string[] Escalades = { EscaladeConstructeur, "escaladeNiveau2" };

    /// <summary>
    /// Commit 78cf408 : à partir de cette date le formulaire ne proposait plus le
    /// résultat, et « nonResolu » n'est qu'une valeur par défaut. Avant, le technicien
    /// la voyait dans une liste : elle garde son sens (à suivre).
    /// </summary>
    public static readonly DateTime ResultatNonSaisissableDepuis = new(2026, 4, 27, 0, 0, 0, DateTimeKind.Utc);

    public const string ProjetEnCours = "enCours";
    public const string ProjetTermine = "termine";

    /// <summary>
    /// Statut d'un service cohérent avec la case « À suivre » : sans elle,
    /// Terminée ; avec elle, le motif reconnu ou « À suivre ». Exception :
    /// un statut choisi à la main dans l'ancien formulaire (voir
    /// <see cref="IsAncienChoix"/>) reste à suivre sans la case, pour qu'un CRI
    /// ancien rouvert puis réenregistré ne change pas de sens.
    /// </summary>
    public static string NormalizeResolution(string? raw, bool aSuivre, DateTime createdAt)
    {
        if (!aSuivre && !IsAncienChoix(raw, createdAt)) return Terminee;
        return raw switch
        {
            "enAttentePieces" => PieceARemplacer,
            "escaladeNiveau2" => EscaladeConstructeur,
            _ when raw != null && Motifs.Contains(raw) => raw,
            _ => ASuivre,
        };
    }

    /// <summary>
    /// Ancien statut « pas terminé » que seul un choix du technicien peut avoir posé :
    /// les trois valeurs jamais mises par défaut, et « nonResolu » tant que le
    /// résultat était saisissable. Même règle que <c>ResolutionStatus.isAncienChoix</c> (app).
    /// </summary>
    public static bool IsAncienChoix(string? raw, DateTime createdAt) => raw switch
    {
        "partiellementResolu" or "enAttentePieces" or "escaladeNiveau2" => true,
        "nonResolu" => createdAt < ResultatNonSaisissableDepuis,
        _ => false,
    };

    /// <summary>« À suivre » déduit d'un ancien statut quand la case manque au JSON.</summary>
    public static bool IsASuivre(string? raw) => raw != null && raw != Terminee && raw != "Résolu";

    public static string? NormalizeProject(string? raw) =>
        raw is null ? null : raw == ProjetTermine ? ProjetTermine : ProjetEnCours;

    /// <summary>Libellé d'un statut de service ou de projet, comme dans l'app.</summary>
    public static string Label(string? resolutionStatus, string? projectStatus = null)
    {
        if (resolutionStatus is null)
            return projectStatus is null ? "-" : NormalizeProject(projectStatus) == ProjetTermine ? "Terminé" : "En cours";
        return NormalizeResolution(resolutionStatus, IsASuivre(resolutionStatus), DateTime.MinValue) switch
        {
            Terminee => "Terminée",
            PieceARemplacer => "À suivre (pièce à remplacer)",
            EscaladeConstructeur => "À suivre (escalade constructeur / éditeur)",
            InterventionAPlanifier => "À suivre (intervention à planifier)",
            AttenteClient => "À suivre (attente client)",
            _ => "À suivre",
        };
    }
}
