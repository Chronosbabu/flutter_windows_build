// ============================================================================
// REPÉRAGE DES ÉLÈVES EN DOUBLE
// Deux sources :
//  1. le journal de synchronisation : le message « Deux élèves différents
//     avaient le même ID (A) : ... a reçu le nouvel ID B » (écrit par
//     l'ancienne version quand un nom était corrigé — souvent un faux
//     conflit qui a créé le doublon) ;
//  2. la ressemblance des noms : mêmes mots, à une faute de frappe près, ou
//     un mot ajouté / retiré (les frères et sœurs, qui ont un prénom
//     différent, ne sont PAS signalés).
// Rien n'est modifié ici : on ne fait que repérer.
// ============================================================================
import '../models.dart';

class PaireDoublon {
  final Eleve a;
  final Eleve b;

  /// Vrai si la synchronisation a elle-même séparé ces deux fiches.
  final bool signaleParSynchro;

  /// ID d'origine (celui qui a été gardé par la synchronisation), si connu.
  final String? idOrigine;

  /// ID donné à la fiche renommée sur cet ordinateur, si connu.
  final String? idRenomme;

  final String raison;

  PaireDoublon({
    required this.a,
    required this.b,
    required this.raison,
    this.signaleParSynchro = false,
    this.idOrigine,
    this.idRenomme,
  });

  String get cle => cleDePaire(a.id, b.id);

  static String cleDePaire(String x, String y) =>
      (x.compareTo(y) <= 0) ? '$x|$y' : '$y|$x';
}

final RegExp _reMessageSynchro = RegExp(
    r"avaient le même ID \(([^)]+)\).*?a reçu le nouvel ID (\S+?) ;");

/// Paires (idOrigine, idRenomme) trouvées dans les entrées du journal.
List<MapEntry<String, String>> pairesDepuisJournal(
    List<Map<String, dynamic>> journal) {
  final out = <MapEntry<String, String>>[];
  for (final entree in journal) {
    final av = entree['avertissements'];
    if (av is! List) continue;
    for (final m in av) {
      final r = _reMessageSynchro.firstMatch(m.toString());
      if (r != null) out.add(MapEntry(r.group(1)!, r.group(2)!));
    }
  }
  return out;
}

String _sansAccents(String s) {
  const avec = 'àâäáãèéêëìíîïòóôöõùúûüçñ';
  const sans = 'aaaaaeeeeiiiiooooouuuucn';
  final sb = StringBuffer();
  for (final c in s.split('')) {
    final i = avec.indexOf(c);
    sb.write(i >= 0 ? sans[i] : c);
  }
  return sb.toString();
}

List<String> motsDuNom(Eleve e) => _sansAccents(
        '${e.nom} ${e.postNom} ${e.prenom}'.toLowerCase())
    .replaceAll(RegExp(r"[^a-z0-9\s]"), ' ')
    .split(RegExp(r'\s+'))
    .where((t) => t.isNotEmpty)
    .toList();

int _distance(String s, String t) {
  if (s == t) return 0;
  if (s.isEmpty) return t.length;
  if (t.isEmpty) return s.length;
  var prev = List<int>.generate(t.length + 1, (i) => i);
  for (var i = 1; i <= s.length; i++) {
    final cur = List<int>.filled(t.length + 1, 0);
    cur[0] = i;
    for (var j = 1; j <= t.length; j++) {
      final cout = s[i - 1] == t[j - 1] ? 0 : 1;
      final a = prev[j] + 1, b = cur[j - 1] + 1, c = prev[j - 1] + cout;
      cur[j] = a < b ? (a < c ? a : c) : (b < c ? b : c);
    }
    prev = cur;
  }
  return prev[t.length];
}

/// Deux mots « presque pareils » : faute de frappe (1 lettre pour un mot
/// court, 2 pour un mot de 7 lettres ou plus).
bool _motsProches(String x, String y) {
  if (x == y) return true;
  final n = x.length < y.length ? x.length : y.length;
  if (n < 4) return false;
  final tolere = n >= 7 ? 2 : 1;
  if ((x.length - y.length).abs() > tolere) return false;
  return _distance(x, y) <= tolere;
}

/// Vrai si tous les mots du nom le plus court se retrouvent (à une faute de
/// frappe près) dans l'autre nom, avec au moins deux mots en commun.
bool nomsRessemblants(Eleve a, Eleve b) {
  var ma = motsDuNom(a);
  var mb = motsDuNom(b);
  if (ma.isEmpty || mb.isEmpty) return false;
  if (ma.length > mb.length) {
    final t = ma;
    ma = mb;
    mb = t;
  }
  if (ma.length < 2) return false;
  final restants = List<String>.from(mb);
  for (final m in ma) {
    var idx = restants.indexOf(m);
    if (idx == -1) idx = restants.indexWhere((r) => _motsProches(m, r));
    if (idx == -1) return false;
    restants.removeAt(idx);
  }
  return true;
}

/// Cherche les doublons dans [eleves] (les élèves d'une même année).
/// [ignorees] : clés de paires que l'utilisateur a déclarées « pas un
/// doublon ».
List<PaireDoublon> detecterDoublons(
  List<Eleve> eleves, {
  List<Map<String, dynamic>> journal = const [],
  Set<String> ignorees = const {},
}) {
  final parId = <String, Eleve>{
    for (final e in eleves)
      if (e.id.isNotEmpty) e.id: e,
  };
  final resultat = <String, PaireDoublon>{};

  for (final p in pairesDepuisJournal(journal)) {
    final a = parId[p.key];
    final b = parId[p.value];
    if (a == null || b == null) continue;
    final cle = PaireDoublon.cleDePaire(a.id, b.id);
    if (ignorees.contains(cle) || resultat.containsKey(cle)) continue;
    resultat[cle] = PaireDoublon(
      a: a,
      b: b,
      signaleParSynchro: true,
      idOrigine: a.id,
      idRenomme: b.id,
      raison: "La synchronisation a séparé ces deux fiches (ID ${a.id} → "
          "${b.id}). C'est souvent le même élève dont le nom a été modifié.",
    );
  }

  // Pré-filtre : on ne compare que les élèves qui ont au moins un mot du nom
  // en commun (ou presque), pour rester rapide avec beaucoup d'élèves.
  final parMot = <String, List<Eleve>>{};
  for (final e in parId.values) {
    for (final m in motsDuNom(e).toSet()) {
      if (m.length >= 3) (parMot[m] ??= []).add(e);
    }
  }
  final dejaVu = <String>{};
  for (final groupe in parMot.values) {
    if (groupe.length < 2 || groupe.length > 400) continue;
    for (var i = 0; i < groupe.length; i++) {
      for (var j = i + 1; j < groupe.length; j++) {
        final a = groupe[i], b = groupe[j];
        final cle = PaireDoublon.cleDePaire(a.id, b.id);
        if (!dejaVu.add(cle)) continue;
        if (ignorees.contains(cle) || resultat.containsKey(cle)) continue;
        if (!nomsRessemblants(a, b)) continue;
        final memeNom = motsDuNom(a).join(' ') == motsDuNom(b).join(' ');
        resultat[cle] = PaireDoublon(
          a: a,
          b: b,
          raison: memeNom
              ? "Même nom complet, matricules différents."
              : "Noms très proches (faute de frappe ou mot ajouté).",
        );
      }
    }
  }

  final liste = resultat.values.toList();
  liste.sort((x, y) {
    if (x.signaleParSynchro != y.signaleParSynchro) {
      return x.signaleParSynchro ? -1 : 1;
    }
    return '${x.a.nom} ${x.a.postNom}'.compareTo('${y.a.nom} ${y.a.postNom}');
  });
  return liste;
}
