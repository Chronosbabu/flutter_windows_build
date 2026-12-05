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

// ============================================================================
// GROUPES DE DOUBLONS
// Un groupe = toutes les fiches qui semblent être le MÊME élève : plusieurs
// matricules, ou le même matricule répété plusieurs fois. Les fiches sont
// gardées telles quelles (objets de la liste), y compris celles qui ont le
// même matricule : c'est à l'utilisateur de choisir ce qui reste.
// ============================================================================
class GroupeDoublon {
  /// Fiches du groupe (au moins deux), dans l'ordre de la liste des élèves.
  final List<Eleve> fiches;

  /// Vrai si la synchronisation a elle-même séparé deux de ces fiches.
  final bool signaleParSynchro;

  /// Explications (une par raison trouvée).
  final List<String> raisons;

  GroupeDoublon({
    required this.fiches,
    required this.raisons,
    this.signaleParSynchro = false,
  });

  /// Clé du groupe : matricules triés (répétitions comprises). Sert à
  /// retenir « ce n'est pas un doublon ». Si le groupe change (fiche
  /// ajoutée), il est de nouveau proposé.
  String get cle => cleDeGroupe(fiches.map((e) => e.id));

  static String cleDeGroupe(Iterable<String> ids) {
    final l = ids.toList()..sort();
    return l.join('|');
  }

  /// Nombre de matricules différents dans le groupe.
  int get nbMatricules => fiches.map((e) => e.id).toSet().length;
}

/// Cherche les groupes de doublons dans [eleves] (les élèves d'une année).
/// [ignorees] : clés de groupes (ou de paires, ancienne version) déclarées
/// « pas un doublon ».
List<GroupeDoublon> detecterGroupesDoublons(
  List<Eleve> eleves, {
  List<Map<String, dynamic>> journal = const [],
  Set<String> ignorees = const {},
}) {
  final n = eleves.length;
  final parent = List<int>.generate(n, (i) => i);
  int racine(int i) {
    while (parent[i] != i) {
      parent[i] = parent[parent[i]];
      i = parent[i];
    }
    return i;
  }

  void unir(int i, int j) {
    final ri = racine(i), rj = racine(j);
    if (ri != rj) parent[rj] = ri;
  }

  final raisonsPaire = <String, Set<String>>{};
  final synchroPaire = <String>{};
  String clePaire(int i, int j) => i < j ? '$i|$j' : '$j|$i';
  void lier(int i, int j, String raison, {bool synchro = false}) {
    if (i == j) return;
    unir(i, j);
    (raisonsPaire[clePaire(i, j)] ??= <String>{}).add(raison);
    if (synchro) synchroPaire.add(clePaire(i, j));
  }

  final indicesParId = <String, List<int>>{};
  for (var i = 0; i < n; i++) {
    final id = eleves[i].id;
    if (id.isNotEmpty) (indicesParId[id] ??= []).add(i);
  }

  // 1. Même matricule répété, avec un nom pareil ou presque.
  indicesParId.forEach((id, idx) {
    for (var x = 0; x < idx.length; x++) {
      for (var y = x + 1; y < idx.length; y++) {
        final a = eleves[idx[x]], b = eleves[idx[y]];
        if (motsDuNom(a).join(' ') == motsDuNom(b).join(' ') ||
            nomsRessemblants(a, b)) {
          lier(idx[x], idx[y], 'Le même matricule ($id) apparaît plusieurs '
              'fois.');
        }
      }
    }
  });

  // 2. Journal de synchronisation.
  for (final p in pairesDepuisJournal(journal)) {
    final ia = indicesParId[p.key] ?? const <int>[];
    final ib = indicesParId[p.value] ?? const <int>[];
    for (final i in ia) {
      for (final j in ib) {
        lier(i, j,
            'La synchronisation a séparé ces fiches (ID ${p.key} → '
            '${p.value}) : souvent le même élève dont le nom a été modifié.',
            synchro: true);
      }
    }
  }

  // 3. Noms identiques ou très proches (matricules différents).
  final parMot = <String, List<int>>{};
  for (var i = 0; i < n; i++) {
    for (final m in motsDuNom(eleves[i]).toSet()) {
      if (m.length >= 3) (parMot[m] ??= []).add(i);
    }
  }
  final dejaVu = <String>{};
  for (final groupe in parMot.values) {
    if (groupe.length < 2 || groupe.length > 400) continue;
    for (var x = 0; x < groupe.length; x++) {
      for (var y = x + 1; y < groupe.length; y++) {
        final i = groupe[x], j = groupe[y];
        if (!dejaVu.add(clePaire(i, j))) continue;
        final a = eleves[i], b = eleves[j];
        if (a.id == b.id) continue; // déjà vu en 1.
        if (!nomsRessemblants(a, b)) continue;
        final memeNom = motsDuNom(a).join(' ') == motsDuNom(b).join(' ');
        lier(
            i,
            j,
            memeNom
                ? 'Même nom complet, matricules différents.'
                : 'Noms très proches (faute de frappe ou mot ajouté).');
      }
    }
  }

  final membres = <int, List<int>>{};
  for (var i = 0; i < n; i++) {
    (membres[racine(i)] ??= []).add(i);
  }
  final out = <GroupeDoublon>[];
  for (final idx in membres.values) {
    if (idx.length < 2) continue;
    final fiches = [for (final i in idx) eleves[i]];
    final ids = fiches.map((e) => e.id).toList();
    final cle = GroupeDoublon.cleDeGroupe(ids);
    if (ignorees.contains(cle)) continue;
    // Ancienne version : une paire ignorée (deux matricules différents).
    if (ids.toSet().length == 2 && ids.length == 2 &&
        ignorees.contains(PaireDoublon.cleDePaire(ids[0], ids[1]))) {
      continue;
    }
    final raisons = <String>{};
    bool synchro = false;
    for (var x = 0; x < idx.length; x++) {
      for (var y = x + 1; y < idx.length; y++) {
        final k = clePaire(idx[x], idx[y]);
        raisons.addAll(raisonsPaire[k] ?? const <String>{});
        if (synchroPaire.contains(k)) synchro = true;
      }
    }
    out.add(GroupeDoublon(
        fiches: fiches, raisons: raisons.toList(), signaleParSynchro: synchro));
  }
  out.sort((x, y) {
    if (x.signaleParSynchro != y.signaleParSynchro) {
      return x.signaleParSynchro ? -1 : 1;
    }
    final a = x.fiches.first, b = y.fiches.first;
    return '${a.nom} ${a.postNom} ${a.prenom}'
        .compareTo('${b.nom} ${b.postNom} ${b.prenom}');
  });
  return out;
}
