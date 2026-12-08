# Notes du projet

- Serveur Flask : /Users/mac/Desktop/jsinf (fichiers principaux : app.py, payment_sync.py ; hébergé sur Render, https://jsinf.onrender.com)
- Le dossier school_data contient des données réelles d'écoles : ne jamais le modifier, le supprimer ni l'écraser.
- Toujours me demander mon accord avant de modifier le serveur.
- Faire une sauvegarde ou un commit avant chaque grosse modification.
- Lancer flutter analyze après chaque changement de l'application.
- Toujours me demander mon accord avant de modifier l'application du promoteur.
- Application du promoteur (Flutter) : /Users/mac/AndroidStudioProjects/edupay (ancien emplacement : "/Users/mac/Desktop/promoteur ", dont le nom se termine par une espace).
- Application des parents (Flutter) : /Users/mac/AndroidStudioProjects/parents
- Ces deux projets sont accessibles en permanence (additionalDirectories dans .claude/settings.local.json) : je peux y lire et écrire du code comme dans ce projet.
- Lancer flutter analyze dans le projet concerné après chaque changement de l'application des parents ou du promoteur.
- Panneau administrateur EduPay (script Python, en console) : /Users/mac/Desktop/admin_adupay.py. C'est mon outil d'administrateur : il appelle les routes /admin/... du serveur (clés de reconnexion, enregistrement des écoles, liste des écoles et abonnements, clés de secours, appareils). Un script voisin, /Users/mac/Desktop/admin_adupay_recuperation.py, télécharge tous les fichiers .json du serveur dans EduPay_Backup.txt sur le Bureau.
- Projet « teste » (ToonStudio, dessins animés qui dansent, Flutter macOS) : /Users/mac/AndroidStudioProjects/teste. Musique → chorégraphie → vidéo MP4 (ffmpeg Homebrew), personnages dessinés + modèles 3D FBX Mixamo (via Blender), mode Clip (chant, synchro des lèvres). Lancer flutter analyze dans ce projet après chaque changement.
