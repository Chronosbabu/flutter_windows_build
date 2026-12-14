// ============================================================================
// DÉPANNAGE DE L'IMPRESSION (Windows)
// ----------------------------------------------------------------------------
// Permet à l'utilisateur de l'école, depuis « Mise en forme des reçus », de
// voir pourquoi les reçus ne sortent plus et de débloquer la file Windows
// SANS script PowerShell à installer et SANS technicien.
//
// Règles de sécurité (voulues) :
//  • Rien n'est ouvert sur le réseau : tout se passe sur ce PC, dans
//    l'application, avec des scripts FIXES écrits ici (aucune commande libre).
//  • On ne vide JAMAIS toute la file : on ne retire qu'UN travail précis
//    (numéro + nom du document revérifiés juste avant), après confirmation.
//  • On ne touche qu'à l'imprimante des reçus (pas aux imprimantes HP…).
//    Le redémarrage du service d'impression garde les travaux des autres
//    imprimantes (ils repartent après le redémarrage).
//  • Aucune réimpression automatique : un reçu retiré n'est PAS réimprimé,
//    l'utilisateur vérifie le papier et fait un duplicata si besoin.
//  • On n'affiche jamais « imprimé » : Windows sait seulement qu'il a
//    transmis le reçu à l'imprimante.
// ============================================================================

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Bits de Win32_PrintJob.StatusMask (JOB_STATUS_*).
class StatutTravail {
  static const int pause = 0x1;
  static const int erreur = 0x2;
  static const int suppression = 0x4;
  static const int envoi = 0x8; // spooling
  static const int impression = 0x10;
  static const int horsLigne = 0x20;
  static const int plusDePapier = 0x40;
  static const int imprime = 0x80;
  static const int supprime = 0x100;
  static const int bloque = 0x200; // blocked_devq
  static const int interventionUtilisateur = 0x400;
  static const int redemarrage = 0x800;
  static const int termine = 0x1000;
  static const int conserve = 0x2000; // retained
}

class TravailImpression {
  final int id;
  final String document;
  final String statut;
  final int masque;
  final DateTime? soumis;
  final int pages;
  final int taille;

  const TravailImpression({
    required this.id,
    required this.document,
    this.statut = '',
    this.masque = 0,
    this.soumis,
    this.pages = 0,
    this.taille = 0,
  });

  factory TravailImpression.fromJson(Map<String, dynamic> j) {
    int n(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
    final s = (j['soumis'] ?? '').toString();
    return TravailImpression(
      id: n(j['id']),
      document: (j['document'] ?? '').toString(),
      statut: (j['statut'] ?? '').toString(),
      masque: n(j['masque']),
      soumis: s.isEmpty ? null : DateTime.tryParse(s),
      pages: n(j['pages']),
      taille: n(j['taille']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'document': document,
    'statut': statut,
    'masque': masque,
    'soumis': soumis?.toIso8601String() ?? '',
    'pages': pages,
    'taille': taille,
  };

  bool _a(int bit) => masque & bit != 0;

  /// Déjà parti selon Windows (conservé après impression, ou terminé).
  bool get estTermine =>
      _a(StatutTravail.conserve) ||
          _a(StatutTravail.termine) ||
          (_a(StatutTravail.imprime) && !_a(StatutTravail.erreur));

  bool get enSuppression =>
      _a(StatutTravail.suppression) || _a(StatutTravail.supprime);

  bool get enPause => _a(StatutTravail.pause);

  bool get enErreur =>
      _a(StatutTravail.erreur) ||
          _a(StatutTravail.horsLigne) ||
          _a(StatutTravail.plusDePapier) ||
          _a(StatutTravail.bloque) ||
          _a(StatutTravail.interventionUtilisateur) ||
          statut.toLowerCase().contains('error');

  bool get estRecuEduPay => document.startsWith('Recu EduPay');

  /// Nom lisible : « Recu EduPay - NOM - Mois » → « NOM - Mois ».
  String get nomLisible {
    if (document.startsWith('Recu EduPay - ')) {
      return document.substring('Recu EduPay - '.length);
    }
    if (document == 'Recu EduPay') return 'Reçu EduPay (élève non indiqué)';
    return document.isEmpty ? 'Document sans nom' : document;
  }

  String get statutFr {
    if (estTermine) return 'Déjà transmis (gardé par Windows)';
    if (enSuppression) return 'En cours de suppression';
    if (_a(StatutTravail.plusDePapier)) return 'Plus de papier';
    if (_a(StatutTravail.horsLigne)) return 'Imprimante hors ligne';
    if (_a(StatutTravail.interventionUtilisateur)) return 'Intervention requise';
    if (enErreur) return 'En erreur';
    if (enPause) return 'En pause';
    if (_a(StatutTravail.impression)) return 'En cours d\'impression';
    if (_a(StatutTravail.envoi)) return 'En préparation';
    if (_a(StatutTravail.redemarrage)) return 'Redémarré';
    return 'En attente';
  }
}

class EtatImpression {
  final bool lectureOk;
  final bool delaiDepasse;
  final String erreur;
  final String spouleur;
  final String spouleurDemarrage;
  final String imprimante;
  final bool imprimanteTrouvee;
  final String statutImprimante;
  final bool horsLigne;
  final int etatErreur; // Win32_Printer.DetectedErrorState
  final List<TravailImpression> travaux;
  final int travauxAutres;
  final List<String> imprimantes;
  final DateTime lueLe;

  EtatImpression({
    this.lectureOk = true,
    this.delaiDepasse = false,
    this.erreur = '',
    this.spouleur = '',
    this.spouleurDemarrage = '',
    required this.imprimante,
    this.imprimanteTrouvee = false,
    this.statutImprimante = '',
    this.horsLigne = false,
    this.etatErreur = 0,
    this.travaux = const [],
    this.travauxAutres = 0,
    this.imprimantes = const [],
    required this.lueLe,
  });

  factory EtatImpression.echec(String imprimante, String erreur,
      {bool delaiDepasse = false}) =>
      EtatImpression(
        lectureOk: false,
        delaiDepasse: delaiDepasse,
        erreur: erreur,
        imprimante: imprimante,
        lueLe: DateTime.now(),
      );

  /// Lit la sortie JSON du script de lecture. Accepte une liste ou un seul
  /// objet pour « travaux » (PowerShell 5.1 aplatit parfois les tableaux).
  factory EtatImpression.fromJson(Map<String, dynamic> j, String imprimante) {
    List<dynamic> liste(Object? v) =>
        v == null ? const [] : (v is List ? v : [v]);
    final travaux = liste(j['travaux'])
        .whereType<Map>()
        .map((m) => TravailImpression.fromJson(Map<String, dynamic>.from(m)))
        .toList();
    int n(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
    return EtatImpression(
      spouleur: (j['spouleur'] ?? '').toString(),
      spouleurDemarrage: (j['spouleurDemarrage'] ?? '').toString(),
      imprimante: imprimante,
      imprimanteTrouvee: j['imprimanteTrouvee'] == true,
      statutImprimante: (j['statutImprimante'] ?? '').toString(),
      horsLigne: j['horsLigne'] == true,
      etatErreur: n(j['etatErreur']),
      travaux: travaux,
      travauxAutres: n(j['travauxAutres']),
      imprimantes: liste(j['imprimantes']).map((e) => '$e').toList(),
      lueLe: DateTime.tryParse('${j['maintenant'] ?? ''}') ?? DateTime.now(),
    );
  }

  bool get spouleurActif => spouleur == 'Running';

  /// Reçus encore à imprimer, dans l'ordre où Windows les traite.
  List<TravailImpression> get enAttente {
    final l = travaux.where((t) => !t.estTermine).toList();
    l.sort((a, b) {
      final sa = a.soumis, sb = b.soumis;
      if (sa != null && sb != null && sa != sb) return sa.compareTo(sb);
      return a.id.compareTo(b.id);
    });
    return l;
  }

  int get nbErreur => enAttente.where((t) => t.enErreur).length;
  int get nbConserves => travaux.where((t) => t.estTermine).length;

  bool get imprimanteEnPause =>
      statutImprimante.toLowerCase().contains('paused');

  /// Problème matériel signalé par Windows (null si aucun).
  String? get problemeMateriel {
    final s = statutImprimante.toLowerCase();
    if (etatErreur == 4 || s.contains('paperout')) {
      return 'L\'imprimante n\'a plus de papier.';
    }
    if (etatErreur == 7 || s.contains('dooropen')) {
      return 'Le capot de l\'imprimante est ouvert.';
    }
    if (etatErreur == 8 || s.contains('paperjam')) {
      return 'Du papier est coincé dans l\'imprimante.';
    }
    if (horsLigne || etatErreur == 9 || s.contains('offline')) {
      return 'L\'imprimante est hors ligne (éteinte, câble USB débranché ou '
          'mal branché).';
    }
    return null;
  }

  String get etatImprimanteFr {
    if (!imprimanteTrouvee) return 'Introuvable dans Windows';
    final p = problemeMateriel;
    if (p != null) return p;
    if (imprimanteEnPause) return 'En pause';
    if (statutImprimante.toLowerCase().contains('error')) return 'En erreur';
    return 'Prête';
  }
}

enum ActionReparation {
  aucune,
  patienter,
  annulerTravail,
  reprendreTravail,
  redemarrerSpouleur,
  demarrerSpouleur,
  reprendreImprimante,
  verifierImprimante,
  choisirImprimante,
}

class Diagnostic {
  final ActionReparation action;
  final bool bloque;
  final String cause;
  final String conseil;
  final TravailImpression? travail;
  final int nbEnAttente;
  final int nbErreur;
  final int nbPartis;

  const Diagnostic({
    required this.action,
    required this.bloque,
    required this.cause,
    this.conseil = '',
    this.travail,
    this.nbEnAttente = 0,
    this.nbErreur = 0,
    this.nbPartis = 0,
  });
}

/// Délai au-delà duquel un reçu qui n'avance pas est considéré bloqué.
/// Un reçu thermique sort normalement en quelques secondes.
const Duration kSeuilBlocage = Duration(seconds: 90);

String _duree(Duration d) {
  if (d.inMinutes >= 60) return '${d.inHours} h ${d.inMinutes % 60} min';
  if (d.inMinutes >= 1) return '${d.inMinutes} min';
  return '${d.inSeconds} s';
}

/// Diagnostic à partir de DEUX lectures faites à quelques secondes
/// d'intervalle ([avant], [apres]) : on regarde si la file avance vraiment
/// avant de parler de blocage. Fonction pure (testée sans Windows).
Diagnostic diagnostiquer(EtatImpression avant, EtatImpression apres,
    {Duration seuil = kSeuilBlocage}) {
  if (!apres.lectureOk) {
    if (apres.delaiDepasse) {
      return const Diagnostic(
        action: ActionReparation.redemarrerSpouleur,
        bloque: true,
        cause: 'Le service d\'impression de Windows ne répond plus.',
        conseil: 'Il faut le redémarrer. Les reçus en attente sont gardés '
            'et repartiront ensuite.',
      );
    }
    return Diagnostic(
      action: ActionReparation.aucune,
      bloque: false,
      cause: 'Impossible de lire l\'état de l\'impression sur ce PC.',
      conseil: apres.erreur,
    );
  }

  if (!apres.spouleurActif) {
    return Diagnostic(
      action: ActionReparation.demarrerSpouleur,
      bloque: true,
      cause: 'Le service d\'impression de Windows est arrêté '
          '(état : ${apres.spouleur.isEmpty ? 'inconnu' : apres.spouleur}).',
      conseil: 'Aucun reçu ne peut sortir tant qu\'il est arrêté. Il faut le '
          'redémarrer.',
    );
  }

  if (!apres.imprimanteTrouvee) {
    return Diagnostic(
      action: ActionReparation.choisirImprimante,
      bloque: true,
      cause: 'L\'imprimante « ${apres.imprimante} » n\'existe plus dans '
          'Windows.',
      conseil: 'Rebranchez le câble USB et allumez l\'imprimante. Si Windows '
          'l\'a réinstallée sous un autre nom, choisissez-la de nouveau dans '
          'les Paramètres d\'EduPay.'
          '${apres.imprimantes.isEmpty ? '' : '\nImprimantes présentes : '
          '${apres.imprimantes.join(', ')}'}',
    );
  }

  final attente = apres.enAttente;
  final nbErr = apres.nbErreur;
  final idsApres = attente.map((t) => t.id).toSet();
  final partis =
      avant.enAttente.where((t) => !idsApres.contains(t.id)).length;

  if (apres.imprimanteEnPause) {
    return Diagnostic(
      action: ActionReparation.reprendreImprimante,
      bloque: true,
      cause: 'L\'imprimante est en pause dans Windows : '
          '${attente.length} reçu(s) attendent.',
      conseil: 'Il faut la remettre en marche.',
      nbEnAttente: attente.length,
      nbErreur: nbErr,
    );
  }

  if (attente.isEmpty) {
    final p = apres.problemeMateriel;
    return Diagnostic(
      action:
      p == null ? ActionReparation.aucune : ActionReparation.verifierImprimante,
      bloque: false,
      cause: 'Aucun reçu en attente dans Windows.',
      conseil: p ?? '',
      nbPartis: partis,
    );
  }

  final tete = attente.first;
  final TravailImpression? teteAvant = avant.enAttente
      .where((t) => t.id == tete.id)
      .cast<TravailImpression?>()
      .firstWhere((_) => true, orElse: () => null);
  final avance = partis > 0 ||
      (teteAvant != null && tete.pages > teteAvant.pages);
  final derriere = attente.length - 1;
  final txtDerriere = derriere > 0
      ? ' et empêche $derriere autre(s) reçu(s) de sortir'
      : '';

  if (avance) {
    return Diagnostic(
      action: ActionReparation.aucune,
      bloque: false,
      cause: 'Les reçus sortent : $partis transmis à l\'imprimante pendant '
          'l\'analyse, ${attente.length} encore en attente.',
      conseil: 'Rien à réparer, patientez.',
      nbEnAttente: attente.length,
      nbErreur: nbErr,
      nbPartis: partis,
    );
  }

  final p = apres.problemeMateriel;
  if (p != null) {
    return Diagnostic(
      action: ActionReparation.verifierImprimante,
      bloque: true,
      cause: '$p ${attente.length} reçu(s) attendent.',
      conseil: 'Réglez ce problème sur l\'imprimante : les reçus repartent '
          'en général tout seuls. S\'ils ne repartent pas, appuyez de nouveau '
          'sur « RELANCER LES IMPRESSIONS ».',
      travail: tete,
      nbEnAttente: attente.length,
      nbErreur: nbErr,
    );
  }

  final Duration? age =
  tete.soumis == null ? null : apres.lueLe.difference(tete.soumis!);
  final txtAge = age == null ? '' : ' depuis ${_duree(age)}';

  if (tete.enSuppression) {
    return Diagnostic(
      action: ActionReparation.redemarrerSpouleur,
      bloque: true,
      cause: 'Windows n\'arrive pas à retirer le reçu « ${tete.nomLisible} »'
          '$txtAge$txtDerriere.',
      conseil: 'Il faut redémarrer le service d\'impression en retirant ce '
          'seul reçu. Les autres reçus sont gardés.',
      travail: tete,
      nbEnAttente: attente.length,
      nbErreur: nbErr,
    );
  }

  if (tete.enPause) {
    return Diagnostic(
      action: ActionReparation.reprendreTravail,
      bloque: true,
      cause: 'Le reçu « ${tete.nomLisible} » est en pause$txtDerriere.',
      conseil: 'Il suffit de le remettre en route.',
      travail: tete,
      nbEnAttente: attente.length,
      nbErreur: nbErr,
    );
  }

  if (tete.enErreur || (age != null && age >= seuil)) {
    return Diagnostic(
      action: ActionReparation.annulerTravail,
      bloque: true,
      cause: 'Le reçu « ${tete.nomLisible} » est bloqué$txtAge '
          '(${tete.statutFr.toLowerCase()})$txtDerriere.',
      conseil: 'On retire uniquement ce reçu de la file Windows : les '
          'autres repartent. Il a pu sortir en partie (par exemple après une '
          'coupure de courant) : vérifiez le papier et, s\'il manque, '
          'réimprimez-le depuis la fiche de l\'élève (duplicata).',
      travail: tete,
      nbEnAttente: attente.length,
      nbErreur: nbErr,
    );
  }

  return Diagnostic(
    action: ActionReparation.patienter,
    bloque: false,
    cause: 'Le reçu « ${tete.nomLisible} » est en cours d\'envoi$txtAge '
        '(${attente.length} en attente).',
    conseil: 'Patientez une minute. Si rien ne sort, appuyez de nouveau sur '
        '« RELANCER LES IMPRESSIONS ».',
    travail: tete,
    nbEnAttente: attente.length,
    nbErreur: nbErr,
  );
}

// ============================================================================
// SCRIPTS POWERSHELL (fixes, paramètres validés)
// ============================================================================

/// Chaîne PowerShell entre apostrophes (aucune interprétation possible).
String psTexte(String s) =>
    "'${s.replaceAll(RegExp(r'[\r\n\x00]'), ' ').replaceAll("'", "''")}'";

String scriptLecture(String imprimante) => '''
\$ErrorActionPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
\$nom = ${psTexte(imprimante)}
\$r = [ordered]@{ spouleur = ''; spouleurDemarrage = ''; imprimanteTrouvee = \$false; statutImprimante = ''; horsLigne = \$false; etatErreur = 0; travaux = @(); travauxAutres = 0; imprimantes = @(); maintenant = '' }
try {
  \$svc = Get-Service -Name Spooler -ErrorAction Stop
  \$r.spouleur = [string]\$svc.Status
  try { \$r.spouleurDemarrage = [string]\$svc.StartType } catch {}
} catch { \$r.spouleur = 'Inconnu' }
if (\$r.spouleur -eq 'Running') {
  \$imps = @(Get-WmiObject -Class Win32_Printer)
  \$r.imprimantes = @(\$imps | ForEach-Object { [string]\$_.Name })
  \$p = \$imps | Where-Object { [string]\$_.Name -eq \$nom } | Select-Object -First 1
  if (\$p) {
    \$r.imprimanteTrouvee = \$true
    \$r.horsLigne = [bool]\$p.WorkOffline
    \$r.etatErreur = [int]\$p.DetectedErrorState
    try { \$r.statutImprimante = [string](Get-Printer -Name \$nom -ErrorAction Stop).PrinterStatus } catch {}
  }
  \$liste = New-Object System.Collections.ArrayList
  \$prefixe = \$nom + ', '
  foreach (\$j in @(Get-WmiObject -Class Win32_PrintJob)) {
    if (([string]\$j.Name).StartsWith(\$prefixe)) {
      \$soumis = ''
      try { \$soumis = ([Management.ManagementDateTimeConverter]::ToDateTime(\$j.TimeSubmitted)).ToString('o') } catch {}
      [void]\$liste.Add([ordered]@{ id = [int]\$j.JobId; document = [string]\$j.Document; statut = [string]\$j.JobStatus; masque = [int64]\$j.StatusMask; soumis = \$soumis; pages = [int]\$j.PagesPrinted; taille = [int64]\$j.Size })
    } else { \$r.travauxAutres++ }
  }
  \$r.travaux = @(\$liste)
}
\$r.maintenant = (Get-Date).ToString('o')
\$r | ConvertTo-Json -Depth 4 -Compress
''';

/// Retire UN travail (le sien : pas besoin d'administrateur), seulement si
/// le numéro ET le nom du document correspondent encore.
String scriptAnnulerTravail(String imprimante, int id, String document) => '''
\$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
\$r = [ordered]@{ ok = \$false; dejaParti = \$false; refuse = \$false; erreur = '' }
try {
  \$cible = ${psTexte(imprimante)} + ', ' + '$id'
  \$j = @(Get-WmiObject -Class Win32_PrintJob | Where-Object { [string]\$_.Name -eq \$cible }) | Select-Object -First 1
  if (-not \$j) { \$r.ok = \$true; \$r.dejaParti = \$true }
  elseif ([string]\$j.Document -ne ${psTexte(document)}) { \$r.erreur = 'Le numéro correspond maintenant à un autre document : rien n est retiré.' }
  else { \$j.Delete(); \$r.ok = \$true }
} catch {
  \$r.erreur = \$_.Exception.Message
  if (\$r.erreur -match 'refus|denied|Access') { \$r.refuse = \$true }
}
\$r | ConvertTo-Json -Compress
''';

String scriptReprendreTravail(String imprimante, int id) => '''
\$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
\$r = [ordered]@{ ok = \$false; erreur = '' }
try {
  \$cible = ${psTexte(imprimante)} + ', ' + '$id'
  \$j = @(Get-WmiObject -Class Win32_PrintJob | Where-Object { [string]\$_.Name -eq \$cible }) | Select-Object -First 1
  if (-not \$j) { \$r.ok = \$true } else { \$v = \$j.Resume(); \$r.ok = (\$v.ReturnValue -eq 0); if (-not \$r.ok) { \$r.erreur = 'Code ' + \$v.ReturnValue } }
} catch { \$r.erreur = \$_.Exception.Message }
\$r | ConvertTo-Json -Compress
''';

/// (Administrateur) Arrête le service d'impression, supprime UNIQUEMENT les
/// fichiers des travaux [ids] de l'imprimante des reçus, puis le redémarre.
/// Tous les autres travaux (toutes imprimantes) restent et repartent.
String scriptRedemarrerSpouleur(
    String imprimante, List<int> ids, String fichierResultat) => '''
\$ErrorActionPreference = 'Stop'
\$r = [ordered]@{ ok = \$false; retires = @(); erreur = '' }
try {
  \$dir = Join-Path \$env:SystemRoot 'System32\\spool\\PRINTERS'
  try {
    \$d = (Get-ItemProperty 'HKLM:\\SYSTEM\\CurrentControlSet\\Control\\Print\\Printers' -ErrorAction Stop).DefaultSpoolDirectory
    if (\$d) { \$dir = [Environment]::ExpandEnvironmentVariables(\$d) }
  } catch {}
  \$ids = @(${ids.map((e) => '$e').join(', ')})
  \$verifies = @()
  if (\$ids.Count -gt 0) {
    \$prefixe = ${psTexte(imprimante)} + ', '
    foreach (\$id in \$ids) {
      \$j = @(Get-WmiObject -Class Win32_PrintJob -ErrorAction SilentlyContinue | Where-Object { [string]\$_.Name -eq (\$prefixe + \$id) })
      if (\$j.Count -gt 0) { \$verifies += \$id }
    }
  }
  & sc.exe stop Spooler | Out-Null
  \$fin = (Get-Date).AddSeconds(25)
  while ((Get-Service Spooler).Status -ne 'Stopped' -and (Get-Date) -lt \$fin) { Start-Sleep -Milliseconds 500 }
  if ((Get-Service Spooler).Status -ne 'Stopped') { Stop-Process -Name spoolsv -Force -ErrorAction SilentlyContinue; Start-Sleep -Seconds 2 }
  foreach (\$id in \$verifies) {
    \$n = '{0:D5}' -f [int]\$id
    foreach (\$ext in @('SPL', 'SHD')) {
      \$f = Join-Path \$dir ('FP' + \$n + '.' + \$ext)
      if (Test-Path -LiteralPath \$f) { Remove-Item -LiteralPath \$f -Force; \$r.retires += ('FP' + \$n + '.' + \$ext) }
    }
  }
  \$svc = Get-Service Spooler
  if ([string]\$svc.StartType -eq 'Disabled') { Set-Service -Name Spooler -StartupType Automatic }
  Start-Service -Name Spooler
  \$r.ok = ((Get-Service Spooler).Status -eq 'Running')
} catch {
  \$r.erreur = \$_.Exception.Message
  try { Start-Service -Name Spooler } catch {}
}
\$r | ConvertTo-Json -Compress | Set-Content -LiteralPath ${psTexte(fichierResultat)} -Encoding UTF8
''';

/// (Administrateur) Remet l'imprimante des reçus en marche : reprise après
/// pause et sortie du mode « hors ligne » forcé.
String scriptReprendreImprimante(String imprimante, String fichierResultat) =>
    '''
\$ErrorActionPreference = 'Stop'
\$r = [ordered]@{ ok = \$false; erreur = '' }
try {
  \$p = @(Get-WmiObject -Class Win32_Printer | Where-Object { [string]\$_.Name -eq ${psTexte(imprimante)} }) | Select-Object -First 1
  if (-not \$p) { throw 'Imprimante introuvable' }
  [void]\$p.Resume()
  if (\$p.WorkOffline) { \$p.WorkOffline = \$false; [void]\$p.Put() }
  \$r.ok = \$true
} catch { \$r.erreur = \$_.Exception.Message }
\$r | ConvertTo-Json -Compress | Set-Content -LiteralPath ${psTexte(fichierResultat)} -Encoding UTF8
''';

// ============================================================================
// EXÉCUTION
// ============================================================================

class ResultatAction {
  final bool ok;
  final bool refuse; // autorisation refusée (UAC ou droits)
  final String message;
  final Map<String, dynamic> details;
  const ResultatAction(this.ok, this.message,
      {this.refuse = false, this.details = const {}});
}

class DepannageImpression {
  static bool _occupe = false;

  /// Une seule opération à la fois (plusieurs clics = ignorés).
  static bool get occupe => _occupe;

  static Future<T> _exclusif<T>(Future<T> Function() f, T siOccupe) async {
    if (_occupe) return siOccupe;
    _occupe = true;
    try {
      return await f();
    } finally {
      _occupe = false;
    }
  }

  /// Lance PowerShell (Windows PowerShell 5.1) avec un script encodé :
  /// aucun souci de guillemets, aucun passage par cmd.exe.
  static Future<({int code, String sortie, bool delai})> _powershell(
      String script, Duration delai) async {
    final units = script.codeUnits;
    final bytes = <int>[];
    for (final u in units) {
      bytes
        ..add(u & 0xff)
        ..add(u >> 8);
    }
    final p = await Process.start('powershell.exe', [
      '-NoProfile',
      '-NonInteractive',
      '-ExecutionPolicy',
      'Bypass',
      '-EncodedCommand',
      base64.encode(bytes),
    ]);
    final out = <int>[];
    final sOut = p.stdout.listen(out.addAll);
    final sErr = p.stderr.listen((_) {});
    int code;
    bool depasse = false;
    try {
      code = await p.exitCode.timeout(delai);
    } on TimeoutException {
      depasse = true;
      p.kill();
      code = -1;
    }
    await sOut.cancel();
    await sErr.cancel();
    return (
    code: code,
    sortie: utf8.decode(out, allowMalformed: true).trim(),
    delai: depasse
    );
  }

  static Map<String, dynamic>? _json(String sortie) {
    // Dernière ligne JSON de la sortie (au cas où un avertissement précède).
    final i = sortie.indexOf('{');
    final k = sortie.lastIndexOf('}');
    if (i < 0 || k < i) return null;
    try {
      final v = jsonDecode(sortie.substring(i, k + 1));
      return v is Map ? Map<String, dynamic>.from(v) : null;
    } catch (_) {
      return null;
    }
  }

  static Future<EtatImpression> lireEtat(String imprimante) async {
    if (!Platform.isWindows) {
      return EtatImpression.echec(imprimante,
          'Disponible seulement sur l\'ordinateur Windows de l\'école.');
    }
    try {
      final r = await _powershell(
          scriptLecture(imprimante), const Duration(seconds: 30));
      if (r.delai) {
        return EtatImpression.echec(
            imprimante, 'Windows n\'a pas répondu en 30 secondes.',
            delaiDepasse: true);
      }
      final j = _json(r.sortie);
      if (j == null) {
        return EtatImpression.echec(imprimante,
            'Réponse illisible de PowerShell (code ${r.code}).');
      }
      return EtatImpression.fromJson(j, imprimante);
    } catch (e) {
      return EtatImpression.echec(imprimante, 'PowerShell indisponible : $e');
    }
  }

  static Future<ResultatAction> annulerTravail(
      String imprimante, TravailImpression t) =>
      _exclusif(() async {
        final r = await _powershell(
            scriptAnnulerTravail(imprimante, t.id, t.document),
            const Duration(seconds: 30));
        final j = _json(r.sortie) ?? const {};
        if (j['ok'] == true) {
          return ResultatAction(
              true,
              j['dejaParti'] == true
                  ? 'Ce reçu n\'était déjà plus dans la file.'
                  : 'Reçu retiré de la file Windows.',
              details: j);
        }
        return ResultatAction(false,
            (j['erreur'] ?? 'Échec (code ${r.code})').toString(),
            refuse: j['refuse'] == true, details: j);
      }, const ResultatAction(false, 'Une opération est déjà en cours.'));

  static Future<ResultatAction> reprendreTravail(
      String imprimante, TravailImpression t) =>
      _exclusif(() async {
        final r = await _powershell(scriptReprendreTravail(imprimante, t.id),
            const Duration(seconds: 30));
        final j = _json(r.sortie) ?? const {};
        return ResultatAction(
            j['ok'] == true,
            j['ok'] == true
                ? 'Reçu remis en route.'
                : (j['erreur'] ?? 'Échec (code ${r.code})').toString(),
            details: j);
      }, const ResultatAction(false, 'Une opération est déjà en cours.'));

  /// Exécute un script fixe EN ADMINISTRATEUR : Windows affiche sa fenêtre
  /// « Voulez-vous autoriser… ? ». Le résultat revient par un fichier.
  static Future<ResultatAction> _enAdministrateur(
      String Function(String fichierResultat) fabrique) async {
    Directory? dir;
    try {
      dir = await Directory.systemTemp.createTemp('edupay_impr_');
      final res = '${dir.path}\\resultat.json';
      final ps1 = File('${dir.path}\\action.ps1');
      // BOM UTF-8 : Windows PowerShell 5.1 lit alors bien les accents.
      await ps1.writeAsBytes(
          [0xEF, 0xBB, 0xBF, ...utf8.encode(fabrique(res))],
          flush: true);
      final lanceur = '''
\$ErrorActionPreference = 'Stop'
try {
  \$p = Start-Process -FilePath 'powershell.exe' -Verb RunAs -WindowStyle Hidden -Wait -PassThru -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "' + ${psTexte(ps1.path)} + '"')
  Write-Output ('{"fin":' + [int]\$p.ExitCode + '}')
} catch { Write-Output '{"refus":true}' }
''';
      final r = await _powershell(lanceur, const Duration(seconds: 150));
      final j = _json(r.sortie) ?? const {};
      if (j['refus'] == true) {
        return const ResultatAction(false,
            'Autorisation refusée : Windows demande l\'accord d\'un compte '
                'administrateur pour cette réparation.',
            refuse: true);
      }
      final f = File(res);
      if (!await f.exists()) {
        return ResultatAction(false,
            r.delai ? 'La réparation a pris trop de temps.' : 'Aucun résultat.');
      }
      final out = _json(await f.readAsString()) ?? const {};
      return ResultatAction(
          out['ok'] == true,
          out['ok'] == true
              ? 'Réparation effectuée.'
              : (out['erreur'] ?? 'Échec').toString(),
          details: out);
    } catch (e) {
      return ResultatAction(false, 'Échec : $e');
    } finally {
      try {
        await dir?.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// Redémarre le service d'impression. [retirer] : le seul reçu bloquant à
  /// retirer (facultatif) ; tous les autres travaux sont gardés.
  static Future<ResultatAction> redemarrerSpouleur(String imprimante,
      {TravailImpression? retirer}) =>
      _exclusif(
              () => _enAdministrateur((res) => scriptRedemarrerSpouleur(
              imprimante, [if (retirer != null) retirer.id], res)),
          const ResultatAction(false, 'Une opération est déjà en cours.'));

  static Future<ResultatAction> reprendreImprimante(String imprimante) =>
      _exclusif(
              () => _enAdministrateur(
                  (res) => scriptReprendreImprimante(imprimante, res)),
          const ResultatAction(false, 'Une opération est déjà en cours.'));

  // --------------------------------------------------------------------------
  // HISTORIQUE DES INCIDENTS (Bureau\EduPay_Logs\incidents_impression.json)
  // --------------------------------------------------------------------------

  static File? _fichierHistorique() {
    final home = Platform.isWindows
        ? Platform.environment['USERPROFILE']
        : Platform.environment['HOME'];
    if (home == null || home.isEmpty) return null;
    final sep = Platform.pathSeparator;
    return File('$home${sep}Desktop${sep}EduPay_Logs$sep'
        'incidents_impression.json');
  }

  static Future<List<Map<String, dynamic>>> historique() async {
    try {
      final f = _fichierHistorique();
      if (f == null || !await f.exists()) return [];
      final v = jsonDecode(await f.readAsString());
      if (v is! List) return [];
      return v.whereType<Map>().map(Map<String, dynamic>.from).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> noterIncident({
    required String imprimante,
    required String cause,
    required String action,
    required String resultat,
    TravailImpression? travail,
  }) async {
    try {
      final f = _fichierHistorique();
      if (f == null) return;
      final liste = await historique();
      liste.insert(0, {
        'date': DateTime.now().toIso8601String(),
        'imprimante': imprimante,
        'cause': cause,
        'action': action,
        'resultat': resultat,
        if (travail != null) 'recu': travail.nomLisible,
        if (travail != null) 'travail': travail.toJson(),
      });
      if (liste.length > 200) liste.removeRange(200, liste.length);
      await f.parent.create(recursive: true);
      await f.writeAsString(
          const JsonEncoder.withIndent(' ').convert(liste),
          flush: true);
    } catch (_) {
      // Ne jamais gêner le dépannage pour un historique.
    }
  }
}
