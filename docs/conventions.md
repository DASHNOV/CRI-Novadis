# Conventions de code — CRI Novadis 2.0

## Nommage

### Dart (Frontend)

| Élément | Convention | Exemple |
|---------|-----------|---------|
| Fichiers | `snake_case.dart` | `cri_projet_controller.dart` |
| Classes | `PascalCase` | `CriProjetFormNotifier`, `CriRemoteRepository` |
| Méthodes / variables | `camelCase` | `saveDraft()`, `isLoading`, `lastAutoSave` |
| Membres privés | `_camelCase` | `_uuid`, `_db`, `_remoteRepo` |
| Constantes | `camelCase` (convention Dart) | `defaultTimeout` |
| Enums — type | `PascalCase` | `ProjectPhase`, `ProjetInterventionType` |
| Enums — valeurs | `camelCase` | `ProjectPhase.etude`, `.enCours`, `.cloture` |
| Providers Riverpod | `camelCaseProvider` | `criProjetFormProvider`, `appDatabaseProvider` |
| State classes | `[Feature]FormState` | `CriProjetFormState` |
| Routes (constantes) | `static const String` + `camelCase` | `static const String criForm = '/cri-form'` |
| Noms de route GoRouter | `kebab-case` | `'cri-new-projet'`, `'site-dashboard'` |

### C# (Backend)

| Élément | Convention | Exemple |
|---------|-----------|---------|
| Fichiers | `PascalCase.cs` | `CRIController.cs`, `JwtService.cs` |
| Classes / méthodes | `PascalCase` | `GetMyCRIs()`, `CreateCRI()` |
| Champs privés | `_camelCase` | `_context`, `_logger`, `_authService` |
| Variables locales | `camelCase` | `userId`, `existing`, `photosDir` |
| Interfaces | `IPascalCase` | `IJwtService`, `IEmailService` |
| Contrôleurs | `[Entité]Controller` | `CRIController`, `AuthController` |
| DTOs | `[Nom]Dto` | `UserDto`, `AuthResponseDto` |

---

## Architecture

### Frontend — Feature-based

```
features/[nom]/
├── screens/        # Pages complètes (routes GoRouter)
├── widgets/        # Composants spécifiques à la feature
├── controllers/    # StateNotifier (logique métier)
├── data/           # Données statiques de la feature (modèles de saisie, listes…)
└── pages/          # Alias de screens si distincts
```

- **State** : Riverpod — `StateNotifierProvider` + classe `[Feature]State` immutable avec `copyWith()`
- **Formulaires** : un fournisseur d'état survit à la page → la page l'initialise (post-frame) et n'affiche son `FormBuilder` qu'ensuite (`_ready`) ; `initialValue` n'est lu qu'une fois
- **Navigation** : GoRouter — routes déclarées dans `AppRouter` avec constantes statiques
- **Réseau** : Dio singleton via `dioProvider` — intercepteur JWT + auto-refresh
- **Offline** : Drift (SQLite) — tables dans `data/local/`
- **Modèles** : `toJson()` / `fromJson()` manuels (pas de code-gen pour les modèles réseau)
- **Widgets** : constructeurs `const` systématiques, `super.key`

### Backend — MVC

```
Controllers/ → Services (interface + impl) → NovadisDbContext → PostgreSQL
```

- **DI** : `AddScoped<IInterface, Impl>()` dans `Program.cs`
- **Réponse API** : toujours `ApiResponse<T>.SuccessResponse(data)` / `ErrorResponse(msg)`
- **Auth** : `[Authorize]` au niveau classe + `[AllowAnonymous]` par action si besoin
- **Autorisation** : par capacité, **jamais** par rôle. Action → `[Authorize(Policy = Capabilities.X)]` ; règle mêlant propriété → `User.HasCapability(Capabilities.X)`. Interdits : `IsInRole("...")`, `[Authorize(Roles = ...)]`.
- **Nouvelle capacité** : l'ajouter dans `Authorization/Capabilities.cs` (constante + ligne de `RolesByCapability`) **et** dans `frontend/lib/core/constants/permissions.dart`, puis un test dans `AuthorizationMatrixTests` / `SupervisorAuthorizationTests`.
- **Valeurs de rôle** : `RoleNames.Technician` / `Admin` / `Supervisor`. Tout rôle lu en base passe par `UserRoleExtensions.Normalize()` avant de sortir (JWT, DTO) — jamais `user.Role` brut. Rôle inconnu → `FromString` renvoie `null`, jamais Technician.
- **User ID** : `User.FindFirst(ClaimTypes.NameIdentifier)?.Value` via helper `GetCurrentUserId()`

### Statistiques & dashboard

- **Calcul côté API uniquement** : le frontend n'agrège jamais de CRI pour un chiffre du dashboard (plus de `DashboardRepository` local).
- **États d'un CRI** : vocabulaire du CRI papier — service Terminée / À suivre (+ motif), projet En cours / Terminé. En code : enums `ResolutionStatus` / `ProjectStatus` (app), `CriStatuses` (API), jamais une chaîne en dur. Libellé affiché par `tryParse(...)?.label` / `CriStatuses.Label` (relisent les anciennes valeurs). Taux de résolution : services rendus seulement, « - » sans service.
- **Un seul filtre** : `StatsFilter` (période alignée sur minuit, `from` / `to`, technicien, site) appliqué par `filter.Apply(query)`. Jamais `UtcNow.AddDays(-n)` ni `isAfter(début)` : le premier jour saisi à minuit serait perdu.
- **Nouvel endpoint de stats** : `[FromQuery] StatsQuery` → `TryToFilter` (400 si incohérent) ; version personnelle dans `PersonalDashboardController` en forçant `TechnicianId` ; ajout d'un cas dans `StatsSqlTranslationTests` (la base InMemory ne vérifie pas la traduction SQL).
- **Frontend** : providers `family` sur `StatsQuery` ; périmètre choisi par `dashboardIsGlobalProvider` (capacité `GlobalStats`) ; erreurs via `DashboardErrorView` (« Réessayer » = `ref.invalidate` du seul provider en échec).
- **Pas de valeur inventée** : une mesure indisponible vaut `null` et s'affiche « — ».
- **Durée moyenne** : `DureeMinutes > 0`, brouillons exclus, Service + Projet. Temps écoulé début → fin : une intervention sur plusieurs jours compte ses nuits (question métier ouverte, cf. `resolved-issues.md` 2026-12-02). Contrôle : `backend/sql/2026-12-02_cri_durees_controle.sql`.

### Horaires d'un CRI

- **Une seule règle de durée** : `intervalMinutes` (`frontend/lib/data/models/intervention_schedule.dart`) = (date de fin, sinon date d'intervention) + heure fin − (date d'intervention + heure début), à la minute. API : `CRIController.ComputeDurationMinutes`, même règle (Projet ; Service = `interventionDurationMinutes` envoyé par l'app). Jamais une heure de fin sans sa date.
- Nouveau CRI : fin = début + 1 h ; `endDate` posé si elle tombe le lendemain (CRI ouvert après 23 h → « plusieurs jours » coché d'office).
- « Heure fin » refusée si durée ≤ 0 (`endNotAfterStartError`, bloque « Suivant » et l'envoi ; brouillons non bloqués). Le validateur lit la valeur du champ, la date / l'heure de début dans le contrôleur.
- Affichage : `formatInterventionDuration` (signe conservé, jamais `%` sur une durée signée).
- Tests d'horaires : `now` injecté (`Cri*Model.empty(now: …)`), heures saisies dans les champs (`test/widgets/cri_horaires_form_test.dart`), jamais l'horloge réelle.

---

## Gestion des erreurs

### Frontend

```dart
// Pattern repository — retourne toujours un type safe, jamais d'exception
Future<List<String>> getTechnicians() async {
  try {
    final response = await _dio.get('/users/technicians');
    return (response.data['data'] as List).map<String>((e) => ...).toList();
  } on DioException catch (e) {
    debugPrint('Erreur récupération techniciens: ${_handleError(e)}');
    return [];  // fallback silencieux
  }
}

// Extraction du message d'erreur API
String _handleError(DioException e) {
  return e.response?.data?['message'] ?? e.message ?? 'Erreur inconnue';
}
```

- Les repositories ne lèvent jamais d'exception — ils retournent des valeurs par défaut (liste vide, `null`)
- `debugPrint` pour les erreurs non-critiques (recherches, autocomplétion)
- Pas de crash — fallback gracieux systématique

### Backend

```csharp
// Pattern action controller
[HttpGet("{id}")]
public async Task<IActionResult> GetCRI(Guid id)
{
    try
    {
        // ...
        return Ok(ApiResponse<CRIForm>.SuccessResponse(cri));
    }
    catch (Exception ex)
    {
        _logger.LogError(ex, "Erreur récupération CRI {Id}", id);
        return StatusCode(500, ApiResponse<object>.ErrorResponse("Erreur interne"));
    }
}
```

- Chaque action wrappée dans `try/catch`
- Log structuré : `_logger.LogError(ex, "message {Param}", param)`
- Jamais de stacktrace au client
- Audit trail : `AuditLog` pour les actions d'authentification

---

## Patterns de réponse API

```csharp
return Ok(ApiResponse<T>.SuccessResponse(data));           // 200
return Ok(ApiResponse<T>.SuccessResponse(data, "msg"));    // 200 avec message
return BadRequest(ApiResponse<T>.ErrorResponse("msg"));    // 400
return Unauthorized(ApiResponse<T>.ErrorResponse("msg"));  // 401
return NotFound(ApiResponse<T>.ErrorResponse("msg"));      // 404
return Forbid();                                           // 403 (pas de wrapper)
return StatusCode(500, ApiResponse<T>.ErrorResponse("msg")); // 500
```

Format JSON systématique :
```json
{ "success": true, "data": <T>, "message": "string?", "errors": [] }
```

Pagination via headers HTTP : `X-Total-Count`, `X-Page`, `X-Page-Size`, `X-Total-Pages`

---

## Thème / Design System (Frontend)

Police : **Inter** (Google Fonts) pour tous les styles de texte.

Tous les tokens sont dans la classe statique `AppTheme` (`core/theme/app_theme.dart`).

### Espacement (base 4px)

```dart
AppTheme.space4   // 4px
AppTheme.space8   // 8px
AppTheme.space12  // 12px
AppTheme.space16  // 16px
AppTheme.space20  // 20px
AppTheme.space24  // 24px
AppTheme.space32  // 32px
AppTheme.space40  // 40px
AppTheme.space48  // 48px
AppTheme.space64  // 64px
```

### Border radius

```dart
AppTheme.radiusSm    // 6px
AppTheme.radiusMd    // 8px
AppTheme.radiusLg    // 12px
AppTheme.radiusXl    // 16px
AppTheme.radiusFull  // 999px (pill)
```

### Couleurs sémantiques (adaptatives light/dark)

```dart
AppTheme.primary         // Noir Novadis (#1A1A1A)
AppTheme.primaryBlue     // Bleu logo (#8BB8E8)
AppTheme.background      // Fond principal
AppTheme.surface         // Fond carte/panel
AppTheme.surfaceVariant  // Fond variante
AppTheme.textPrimary     // Texte principal
AppTheme.textSecondary   // Texte secondaire
AppTheme.success / .warning / .error / .info
```

Mécanisme light/dark : interpolation via `AppTheme.themeT` (0.0 = light, 1.0 = dark).  
Ne jamais utiliser de couleurs hardcodées — toujours passer par `AppTheme`.

### Animations

```dart
AppTheme.animFast    // 150ms
AppTheme.animNormal  // 250ms
AppTheme.animSlow    // 350ms
```

### Ombres

```dart
AppTheme.shadowSm  // légère
AppTheme.shadowMd  // standard
AppTheme.shadowLg  // forte
```

---

## Commentaires

### Backend (C#)

```csharp
/// <summary>📧 POST /api/auth/login — Demander un code OTP</summary>
```

- XML doc (`/// <summary>`) sur tous les endpoints publics
- Émojis pour repérage visuel : 📧 email, ✅ succès, ⚠️ avertissement
- Commentaires inline en **français**

### Frontend (Dart)

- **Droits** : `ref.watch(permissionsProvider).hasPermission(Permission.x)` — jamais `role == 'Admin'`. Le front masque, l'API décide.
- **Rôle** : enum `UserRole` (`models/user_role.dart`) ; `UserRole.fromString` renvoie `null` pour un rôle inconnu ; libellé UI via `.label`.

- `///` uniquement sur les classes et méthodes publiques complexes
- Commentaires inline en **français**
- Pas de commentaire sur l'évident

---

## Configuration backend

Structure `appsettings.json` :

```json
{
  "ConnectionStrings": { "DefaultConnection": "" },
  "Jwt": { "SecretKey", "Issuer", "Audience", "ExpiryMinutes", "RefreshExpiryDays" },
  "Email": { "SmtpHost", "SmtpPort", "Username", "Password", "FromAddress", "FromName" },
  "Auth": { "CodeExpiryMinutes", "MagicLinkExpiryMinutes", "MaxFailedAttempts", "LockoutDurationMinutes" },
  "Retention": { "AuditLogDays", "AuthAttemptDays", "RevokedTokenDays" },
  "Cors": { "AllowedOrigins": [] }
}
```

Valeurs sensibles dans `.env` (jamais committé) — chargé via `DotNetEnv` au démarrage.

---

## Git

### Branches

| Préfixe | Usage |
|---------|-------|
| `feature/xxx` | Nouvelle fonctionnalité |
| `fix/xxx` | Correction de bug |
| `doc_xxx` | Documentation uniquement |
| `dev` | Branche de développement / intégration — **ne déploie pas** |
| `main` | **Production** — déclenche les déploiements |

> ⚠️ `main` et `dev` ont échangé leurs rôles le 2026-09-07. Auparavant `dev` déployait et
> `master` servait de branche de production. Toute documentation ou script mentionnant
> encore `master`, ou un déploiement depuis `dev`, est périmé.

### CI/CD triggers

- Push ou PR sur `dev` → tests CI uniquement
- Push sur `main` → tests CI, puis déploiement API (si `backend/**` ou `docker-compose.yml` modifié) et déploiement Vercel (si `frontend/**` modifié)

Flux nominal : `feature/xxx` → `dev` (tests) → `main` (tests + déploiement).

### Compilation conditionnelle et modèle EF

**Jamais de `#if DEBUG` sur une propriété mappée par EF, ni sur rien qui change le modèle.**
Le snapshot des migrations est généré en Debug ; le build Release (production) aurait un
modèle différent, et depuis EF Core 9 `Migrate()` échoue au démarrage
(`PendingModelChangesWarning`) — l'API ne démarre plus. Garde-fou :
`MigrationSnapshotTests` (la CI teste en Release). En développement, le code OTP est
journalisé (`#if DEBUG` sur le **log** seulement).

### Taille des fichiers upload

Limite globale : **50 MB** (`[RequestSizeLimit(52_428_800)]`)  
Types MIME autorisés pour les photos : `image/jpeg`, `image/jpg`, `image/png`, `image/webp`
