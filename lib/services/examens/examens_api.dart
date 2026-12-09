// ====================================================================
// 📝 EXAMENS — appels au serveur depuis l'application de l'école
// --------------------------------------------------------------------
// Les enseignants composent leurs examens dans l'application « EduPay
// Enseignant » et les envoient ; l'école les reçoit ici. Le jeton
// d'appareil est ajouté automatiquement (AuthHttpClient, voir main.dart).
// ====================================================================

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../frais_scolaires.dart' show serverUrl;
import 'examen.dart';

class ErreurExamens implements Exception {
  final String message;
  ErreurExamens(this.message);
  @override
  String toString() => message;
}

class AffectationEnseignant {
  String classe;
  String section;
  bool toutesMatieres;
  List<String> matieres;

  AffectationEnseignant({
    required this.classe,
    this.section = '',
    this.toutesMatieres = false,
    List<String>? matieres,
  }) : matieres = matieres ?? [];

  factory AffectationEnseignant.fromJson(Map j) => AffectationEnseignant(
        classe: '${j['classe'] ?? ''}',
        section: '${j['section'] ?? ''}',
        toutesMatieres: j['toutes_matieres'] == true,
        matieres: (j['matieres'] as List? ?? []).map((e) => '$e').toList(),
      );

  Map<String, dynamic> toJson() => {
        'classe': classe,
        'section': section,
        'toutes_matieres': toutesMatieres,
        'matieres': matieres,
      };

  String get matieresLabel =>
      toutesMatieres ? 'Toutes les matières' : matieres.join(', ');
}

class Enseignant {
  String id;
  String nom;
  String telephone;
  List<AffectationEnseignant> affectations;
  String derniereConnexion;
  int appareils;

  Enseignant({
    this.id = '',
    this.nom = '',
    this.telephone = '',
    List<AffectationEnseignant>? affectations,
    this.derniereConnexion = '',
    this.appareils = 0,
  }) : affectations = affectations ?? [];

  factory Enseignant.fromJson(Map j) => Enseignant(
        id: '${j['id'] ?? ''}',
        nom: '${j['nom'] ?? ''}',
        telephone: '${j['telephone'] ?? ''}',
        affectations: (j['affectations'] as List? ?? [])
            .map((a) => AffectationEnseignant.fromJson(a as Map))
            .toList(),
        derniereConnexion: '${j['last_login'] ?? ''}',
        appareils: (j['appareils'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        if (id.isNotEmpty) 'id': id,
        'nom': nom,
        'telephone': telephone,
        'affectations': affectations.map((a) => a.toJson()).toList(),
      };
}

class ExamensApi {
  final String codeEcole;
  ExamensApi(this.codeEcole);

  Future<Map<String, dynamic>> _get(String chemin,
      [Map<String, String> params = const {}]) async {
    final uri = Uri.parse('$serverUrl$chemin')
        .replace(queryParameters: {'school_code': codeEcole, ...params});
    return _lire(() => http.get(uri), const Duration(seconds: 60));
  }

  Future<Map<String, dynamic>> _post(String chemin, Map body) async {
    final corps = jsonEncode({'school_code': codeEcole, ...body});
    return _lire(
      () => http.post(Uri.parse('$serverUrl$chemin'),
          headers: {'Content-Type': 'application/json'}, body: corps),
      const Duration(seconds: 40),
    );
  }

  Future<Map<String, dynamic>> _lire(
      Future<http.Response> Function() requete, Duration delai) async {
    try {
      final r = await requete().timeout(delai);
      Map<String, dynamic> data = {};
      try {
        data = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
      } catch (_) {}
      if (r.statusCode == 200) return data;
      if (r.statusCode == 404 && data.isEmpty) {
        throw ErreurExamens('Le serveur n\'a pas encore le service des '
            'examens (mise à jour du serveur nécessaire).');
      }
      throw ErreurExamens(
          '${data['error'] ?? 'Erreur du serveur (${r.statusCode}).'}');
    } on ErreurExamens {
      rethrow;
    } on TimeoutException {
      throw ErreurExamens('Le serveur ne répond pas. Réessayez.');
    } catch (_) {
      throw ErreurExamens('Pas de connexion internet.');
    }
  }

  // Enseignants -------------------------------------------------------
  Future<List<Enseignant>> enseignants() async {
    final r = await _get('/school/exams/teachers');
    return (r['teachers'] as List? ?? [])
        .map((t) => Enseignant.fromJson(t as Map))
        .toList();
  }

  /// Crée ou modifie un enseignant. Renvoie le code d'accès s'il est nouveau.
  Future<(Enseignant, String?)> enregistrerEnseignant(
      Enseignant e, String nomEcole) async {
    final r = await _post('/school/exams/save_teacher',
        {'school_name': nomEcole, 'teacher': e.toJson()});
    return (
      Enseignant.fromJson(r['teacher'] as Map),
      r['code'] as String?,
    );
  }

  Future<String> nouveauCode(String idEnseignant) async {
    final r = await _post(
        '/school/exams/reset_teacher_code', {'teacher_id': idEnseignant});
    return '${r['code']}';
  }

  Future<void> supprimerEnseignant(String idEnseignant) =>
      _post('/school/exams/delete_teacher', {'teacher_id': idEnseignant});

  // Examens -----------------------------------------------------------
  Future<List<Map<String, dynamic>>> examens() async {
    final r = await _get('/school/exams/list');
    return (r['exams'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  Future<Examen> examen(String id) async {
    final r = await _get('/school/exams/get', {'id': id});
    return Examen.fromJson(Map<String, dynamic>.from(r['exam'] as Map));
  }

  Future<void> statut(String id, String statut, {String remarque = ''}) =>
      _post('/school/exams/set_status',
          {'id': id, 'statut': statut, 'remarque': remarque});

  Future<void> supprimer(String id) =>
      _post('/school/exams/delete', {'id': id});
}
