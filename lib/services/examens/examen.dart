// ====================================================================
// 📝 MODÈLE D'UN EXAMEN
// --------------------------------------------------------------------
// Fichier PARTAGÉ : la même copie existe dans l'application de l'école
// (c_schollapp/lib/services/examens/examen.dart). Modifier les deux
// ensemble pour que le PDF imprimé à l'école soit identique à l'aperçu
// de l'enseignant.
//
// Un examen = un en-tête (classe, matière, titre…) + une liste de BLOCS :
//   section    titre d'une partie (ex. « I. GRAMMAIRE »)
//   texte      texte libre (texte de lecture, consigne…)
//   question   question + espace de réponse (lignes, cadre, quadrillage)
//   qcm        question à choix multiples (cases à cocher)
//   vrai_faux  affirmations à cocher Vrai / Faux
//   relier     deux colonnes à relier par des flèches
//   trous      texte à trous (les « ... » deviennent des pointillés)
//   tableau    tableau (cases vides = à remplir par l'élève)
//   image      photo, image importée ou dessin fait sur le téléphone
//
// Les formules de mathématiques s'écrivent entre $ … $ dans n'importe quel
// texte (notation LaTeX, insérée par le clavier de maths de l'application).
// Le téléphone les transforme en images (map « formules ») pour le PDF.
// ====================================================================

import 'dart:math';

String nouvelId() {
  final r = Random.secure();
  return List.generate(16, (_) => r.nextInt(16).toRadixString(16)).join();
}

double _toDouble(dynamic v) {
  if (v is num) return v.toDouble();
  return double.tryParse('${v ?? ''}'.replaceAll(',', '.')) ?? 0;
}

int _toInt(dynamic v, int defaut) {
  if (v is num) return v.toInt();
  return int.tryParse('${v ?? ''}') ?? defaut;
}

List<String> _strings(dynamic v) =>
    (v as List? ?? []).map((e) => '${e ?? ''}').toList();

class TypeBloc {
  static const section = 'section';
  static const texte = 'texte';
  static const question = 'question';
  static const qcm = 'qcm';
  static const vraiFaux = 'vrai_faux';
  static const relier = 'relier';
  static const trous = 'trous';
  static const tableau = 'tableau';
  static const image = 'image';

  /// Blocs qui portent un numéro de question.
  static const numerotes = {question, qcm, vraiFaux, relier, trous, tableau};

  static String libelle(String type) =>
      const {
        section: 'Titre de partie',
        texte: 'Texte / lecture',
        question: 'Question',
        qcm: 'Choix multiple (QCM)',
        vraiFaux: 'Vrai ou faux',
        relier: 'Relier',
        trous: 'Texte à trous',
        tableau: 'Tableau',
        image: 'Image / dessin',
      }[type] ??
      type;
}

/// Espace laissé à l'élève pour répondre.
class TypeReponse {
  static const lignes = 'lignes';
  static const cadre = 'cadre';
  static const quadrillage = 'quadrillage';
  static const aucune = 'aucune';

  static String libelle(String t) =>
      const {
        lignes: 'Lignes pour écrire',
        cadre: 'Cadre vide',
        quadrillage: 'Quadrillage (calculs, figures)',
        aucune: 'Pas d\'espace',
      }[t] ??
      t;
}

class Bloc {
  String id;
  String type;
  String texte;
  double points;

  // question (et image numérotée)
  String reponse;
  int nbLignes;
  double hauteurCm;

  // qcm / vrai_faux / relier
  List<String> choix;
  bool plusieursReponses;
  List<String> gauche;
  List<String> droite;

  // tableau
  List<List<String>> cellules;
  bool entete;

  // image
  String imageId;
  String taille; // petite | moyenne | grande | pleine
  Map<String, dynamic>? dessin; // traits du dessin (pour le modifier)

  Bloc({
    String? id,
    required this.type,
    this.texte = '',
    this.points = 0,
    this.reponse = TypeReponse.lignes,
    this.nbLignes = 3,
    this.hauteurCm = 4,
    List<String>? choix,
    this.plusieursReponses = false,
    List<String>? gauche,
    List<String>? droite,
    List<List<String>>? cellules,
    this.entete = true,
    this.imageId = '',
    this.taille = 'moyenne',
    this.dessin,
  }) : id = id ?? nouvelId(),
       choix = choix ?? [],
       gauche = gauche ?? [],
       droite = droite ?? [],
       cellules = cellules ?? [];

  /// Porte un numéro de question (une image avec une question ou des
  /// points devient aussi une question numérotée).
  bool get numerote =>
      TypeBloc.numerotes.contains(type) ||
      (type == TypeBloc.image && (texte.trim().isNotEmpty || points > 0));

  factory Bloc.nouveau(String type) {
    switch (type) {
      case TypeBloc.qcm:
        return Bloc(type: type, choix: ['', '', ''], points: 1);
      case TypeBloc.vraiFaux:
        return Bloc(
          type: type,
          choix: ['', ''],
          points: 1,
          texte: 'Répondez par vrai ou faux.',
        );
      case TypeBloc.relier:
        return Bloc(
          type: type,
          gauche: ['', '', ''],
          droite: ['', '', ''],
          points: 1,
          texte: 'Reliez par une flèche.',
        );
      case TypeBloc.trous:
        return Bloc(
          type: type,
          points: 1,
          choix: ['', ''],
          texte: 'Complétez par le mot qui convient.',
        );
      case TypeBloc.tableau:
        return Bloc(
          type: type,
          points: 1,
          cellules: [
            ['', '', ''],
            ['', '', ''],
            ['', '', ''],
          ],
        );
      case TypeBloc.question:
        return Bloc(type: type, points: 1);
      default:
        return Bloc(type: type, reponse: TypeReponse.aucune, nbLignes: 0);
    }
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type,
    if (texte.isNotEmpty) 'texte': texte,
    if (points != 0) 'points': points,
    if (type == TypeBloc.question || type == TypeBloc.image) ...{
      'reponse': reponse,
      'nb_lignes': nbLignes,
      'hauteur_cm': hauteurCm,
    },
    if (choix.isNotEmpty) 'choix': choix,
    if (plusieursReponses) 'plusieurs_reponses': true,
    if (gauche.isNotEmpty) 'gauche': gauche,
    if (droite.isNotEmpty) 'droite': droite,
    if (type == TypeBloc.tableau) ...{'cellules': cellules, 'entete': entete},
    if (type == TypeBloc.image) ...{
      'image_id': imageId,
      'taille': taille,
      if (dessin != null) 'dessin': dessin,
    },
  };

  factory Bloc.fromJson(Map<String, dynamic> j) => Bloc(
    id: (j['id'] ?? '').toString().isEmpty ? null : '${j['id']}',
    type: '${j['type'] ?? TypeBloc.texte}',
    texte: '${j['texte'] ?? ''}',
    points: _toDouble(j['points']),
    reponse: '${j['reponse'] ?? TypeReponse.lignes}',
    nbLignes: _toInt(j['nb_lignes'], 3),
    hauteurCm: _toDouble(j['hauteur_cm'] ?? 4),
    choix: _strings(j['choix']),
    plusieursReponses: j['plusieurs_reponses'] == true,
    gauche: _strings(j['gauche']),
    droite: _strings(j['droite']),
    cellules: (j['cellules'] as List? ?? []).map((r) => _strings(r)).toList(),
    entete: j['entete'] != false,
    imageId: '${j['image_id'] ?? ''}',
    taille: '${j['taille'] ?? 'moyenne'}',
    dessin: j['dessin'] is Map
        ? Map<String, dynamic>.from(j['dessin'] as Map)
        : null,
  );

  Bloc copie() => Bloc.fromJson(toJson())..id = nouvelId();
}

/// Image d'une formule de maths, prête pour le PDF.
class FormuleImage {
  final String png; // base64
  final double largeur; // taille « logique » au moment du rendu
  final double hauteur;
  final double taillePolice;

  const FormuleImage({
    required this.png,
    required this.largeur,
    required this.hauteur,
    required this.taillePolice,
  });

  Map<String, dynamic> toJson() => {
    'png': png,
    'w': largeur,
    'h': hauteur,
    'fs': taillePolice,
  };

  factory FormuleImage.fromJson(Map<String, dynamic> j) => FormuleImage(
    png: '${j['png'] ?? ''}',
    largeur: _toDouble(j['w']),
    hauteur: _toDouble(j['h']),
    taillePolice: _toDouble(j['fs'] ?? 20),
  );
}

class Examen {
  /// Identifiant local (brouillon sur le téléphone).
  String localId;

  /// Identifiant donné par le serveur après le premier envoi.
  String? id;

  String classe;
  String section;
  String matiere;
  String titre;
  String periode;
  String dateExamen;
  String duree;
  String anneeScolaire;
  String consignes;
  double noteSur; // 0 = total des points des questions
  String ecole;
  String enseignant;
  List<Bloc> blocs;
  Map<String, String> images; // id → base64 (jpg/png)
  Map<String, FormuleImage> formules; // latex → image

  // Renseignés par le serveur
  String statut;
  String remarque;
  int version;
  String envoyeLe;
  bool dejaImprime;
  String modifieLe;

  Examen({
    String? localId,
    this.id,
    this.classe = '',
    this.section = '',
    this.matiere = '',
    this.titre = '',
    this.periode = '',
    this.dateExamen = '',
    this.duree = '',
    this.anneeScolaire = '',
    this.consignes = '',
    this.noteSur = 0,
    this.ecole = '',
    this.enseignant = '',
    List<Bloc>? blocs,
    Map<String, String>? images,
    Map<String, FormuleImage>? formules,
    this.statut = '',
    this.remarque = '',
    this.version = 0,
    this.envoyeLe = '',
    this.dejaImprime = false,
    this.modifieLe = '',
  }) : localId = localId ?? nouvelId(),
       blocs = blocs ?? [],
       images = images ?? {},
       formules = formules ?? {};

  double get totalPoints =>
      blocs.fold(0.0, (s, b) => s + (b.numerote ? b.points : 0));

  double get noteFinale => noteSur > 0 ? noteSur : totalPoints;

  int get nbQuestions => blocs.where((b) => b.numerote).length;

  /// Toutes les formules ($…$) utilisées dans l'examen.
  Set<String> get latexUtilises {
    final out = <String>{};
    void scan(String t) {
      for (final s in decouperMaths(t)) {
        if (s.maths && s.texte.trim().isNotEmpty) out.add(s.texte.trim());
      }
    }

    scan(consignes);
    for (final b in blocs) {
      scan(b.texte);
      b.choix.forEach(scan);
      b.gauche.forEach(scan);
      b.droite.forEach(scan);
      for (final r in b.cellules) {
        r.forEach(scan);
      }
    }
    return out;
  }

  /// Retire les images et formules qui ne servent plus.
  void nettoyer() {
    final utilisees = blocs
        .where((b) => b.type == TypeBloc.image)
        .map((b) => b.imageId)
        .toSet();
    images.removeWhere((k, _) => !utilisees.contains(k));
    final latex = latexUtilises;
    formules.removeWhere((k, _) => !latex.contains(k));
  }

  Map<String, dynamic> toJson() => {
    'local_id': localId,
    if (id != null) 'id': id,
    'classe': classe,
    'section': section,
    'matiere': matiere,
    'titre': titre,
    'periode': periode,
    'date_examen': dateExamen,
    'duree': duree,
    'annee_scolaire': anneeScolaire,
    'consignes': consignes,
    'note_sur': noteSur,
    'total_points': noteFinale,
    'ecole': ecole,
    'enseignant': enseignant,
    'blocs': blocs.map((b) => b.toJson()).toList(),
    'images': images,
    'formules': formules.map((k, v) => MapEntry(k, v.toJson())),
    if (statut.isNotEmpty) 'statut': statut,
    if (remarque.isNotEmpty) 'remarque': remarque,
    if (version > 0) 'version': version,
    if (envoyeLe.isNotEmpty) 'envoye_at': envoyeLe,
    if (dejaImprime) 'deja_imprime': true,
    if (modifieLe.isNotEmpty) 'modifie_le': modifieLe,
  };

  factory Examen.fromJson(Map<String, dynamic> j) => Examen(
    localId: (j['local_id'] ?? '').toString().isEmpty
        ? null
        : '${j['local_id']}',
    id: (j['id'] ?? '').toString().isEmpty ? null : '${j['id']}',
    classe: '${j['classe'] ?? ''}',
    section: '${j['section'] ?? ''}',
    matiere: '${j['matiere'] ?? ''}',
    titre: '${j['titre'] ?? ''}',
    periode: '${j['periode'] ?? ''}',
    dateExamen: '${j['date_examen'] ?? ''}',
    duree: '${j['duree'] ?? ''}',
    anneeScolaire: '${j['annee_scolaire'] ?? ''}',
    consignes: '${j['consignes'] ?? ''}',
    noteSur: _toDouble(j['note_sur']),
    ecole: '${j['ecole'] ?? ''}',
    enseignant: '${j['enseignant'] ?? j['teacher_nom'] ?? ''}',
    blocs: (j['blocs'] as List? ?? [])
        .whereType<Map>()
        .map((b) => Bloc.fromJson(Map<String, dynamic>.from(b)))
        .toList(),
    images: (j['images'] as Map? ?? {}).map((k, v) => MapEntry('$k', '$v')),
    formules: (j['formules'] as Map? ?? {}).map(
      (k, v) => MapEntry(
        '$k',
        FormuleImage.fromJson(Map<String, dynamic>.from(v as Map? ?? {})),
      ),
    ),
    statut: '${j['statut'] ?? ''}',
    remarque: '${j['remarque'] ?? ''}',
    version: _toInt(j['version'], 0),
    envoyeLe: '${j['envoye_at'] ?? ''}',
    dejaImprime: j['deja_imprime'] == true,
    modifieLe: '${j['modifie_le'] ?? ''}',
  );
}

// --------------------------------------------------------------------
// Découpage « texte $formule$ texte »
// --------------------------------------------------------------------
class Segment {
  final bool maths;
  final String texte;
  const Segment(this.maths, this.texte);
}

/// Découpe un texte en morceaux normaux et en formules ($…$).
/// Un « $ » seul (sans fermeture) reste du texte normal.
List<Segment> decouperMaths(String texte) {
  final out = <Segment>[];
  var i = 0;
  final buf = StringBuffer();
  while (i < texte.length) {
    final c = texte[i];
    if (c == r'$') {
      final fin = texte.indexOf(r'$', i + 1);
      if (fin > i + 1) {
        if (buf.isNotEmpty) {
          out.add(Segment(false, buf.toString()));
          buf.clear();
        }
        out.add(Segment(true, texte.substring(i + 1, fin)));
        i = fin + 1;
        continue;
      }
    }
    buf.write(c);
    i++;
  }
  if (buf.isNotEmpty) out.add(Segment(false, buf.toString()));
  return out;
}

/// Année scolaire en RDC : de septembre à juillet.
String anneeScolaireActuelle([DateTime? d]) {
  final n = d ?? DateTime.now();
  final debut = n.month >= 8 ? n.year : n.year - 1;
  return '$debut-${debut + 1}';
}

String formatPoints(double p) =>
    p == p.roundToDouble() ? p.toInt().toString() : p.toStringAsFixed(1);
