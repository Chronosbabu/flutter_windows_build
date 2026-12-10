import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'services/device_auth.dart';
import 'services/reparation_reglages.dart';

class AppState extends ChangeNotifier {
  bool isDarkMode = false;
  String schoolName = "EduPay School RDC";
  String? schoolCode;
  String? backupPassword;

  /// Mode « Communication seulement » : l'école n'utilise que la
  /// communication avec les parents (élèves, discipline, messagerie,
  /// clés d'accès). Les écrans de paiement et de frais sont masqués.
  bool communicationSeulement = false;

  bool initialized = false;

  AppState() {
    _loadPreferences();
  }

  Future<void> _loadPreferences() async {
    // 🛠️ Quoi qu'il arrive, le chargement se termine : si les réglages
    // sont illisibles, on tente une réparation puis on réessaie ; en
    // dernier recours l'application s'ouvre sur l'écran de connexion au
    // lieu de rester bloquée sur le rond de chargement.
    try {
      SharedPreferences prefs;
      try {
        prefs = await SharedPreferences.getInstance()
            .timeout(const Duration(seconds: 15));
      } catch (_) {
        await ReparationReglages.verifier();
        prefs = await SharedPreferences.getInstance()
            .timeout(const Duration(seconds: 15));
      }
      isDarkMode = prefs.getBool('isDarkMode') ?? false;
      schoolName = prefs.getString('schoolName') ?? "EduPay School RDC";
      schoolCode = prefs.getString('schoolCode');
      backupPassword = prefs.getString('backupPassword');
      communicationSeulement =
          prefs.getBool('communicationSeulement') ?? false;
    } catch (e) {
      debugPrint('Lecture des réglages impossible : $e');
    } finally {
      initialized = true;
      notifyListeners();
    }
  }

  Future<void> toggleTheme() async {
    isDarkMode = !isDarkMode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('isDarkMode', isDarkMode);
    notifyListeners();
  }

  Future<void> setCommunicationSeulement(bool value) async {
    communicationSeulement = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('communicationSeulement', value);
    notifyListeners();
  }

  Future<void> updateSchoolName(String newName) async {
    schoolName = newName.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('schoolName', schoolName);
    notifyListeners();
  }

  Future<void> setSchoolCode(String code) async {
    final normalized =
    code.trim().toUpperCase().replaceAll(RegExp(r'\s+'), '');
    schoolCode = normalized;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('schoolCode', schoolCode!);
    notifyListeners();
  }

  Future<void> setBackupPassword(String password) async {
    backupPassword = password.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('backupPassword', backupPassword!);
    notifyListeners();
  }

  // ⚡ AJOUTÉ — cette méthode était appelée depuis settings_screen.dart
  // (_deconnexion) mais n'était jamais définie, provoquant l'erreur de
  // compilation "The method 'logout' isn't defined for the type
  // 'AppState'". Elle efface la session complète (code école, mot de
  // passe, nom d'école) à la fois en mémoire et dans SharedPreferences,
  // pour repartir sur RecoveryScreen totalement vierge.
  Future<void> logout({bool serveur = true}) async {
    // 🔐 Retire aussi cet ordinateur de la liste des appareils connectés.
    if (serveur) await DeviceAuth.instance.deconnecterServeur();
    await DeviceAuth.instance.effacer();
    schoolCode = null;
    backupPassword = null;
    schoolName = "EduPay School RDC";
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('schoolCode');
    await prefs.remove('backupPassword');
    await prefs.remove('schoolName');
    notifyListeners();
  }
}