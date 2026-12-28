# Diffusion Volley pour iPhone

Filme un match de volleyball, affiche le tableau de pointage et les commanditaires sur l'image, et diffuse en direct vers YouTube, Facebook ou un serveur RTMP. Les matchs, les commanditaires et les destinations sont gardés dans l'application Base44 [Diffusion Volleyball](https://diffusion-volleyball-ffe17fea.base44.app).

## Installer sur votre iPhone

Il faut un Mac avec Xcode 26, un iPhone avec iOS 17 ou plus récent, un câble et un compte Apple gratuit.

1. Ouvrez `DiffusionVolley.xcodeproj` dans Xcode. Le premier chargement télécharge HaishinKit.
2. Dans Xcode, Settings, Accounts, ajoutez votre compte Apple.
3. Sélectionnez le projet, la cible DiffusionVolley, puis Signing & Capabilities. Choisissez votre équipe « Personal Team ». Si Xcode refuse l'identifiant, changez `app.diffusionvolley.ios` pour un nom qui vous est propre.
4. Branchez l'iPhone, choisissez-le en haut de la fenêtre et appuyez sur le bouton de lecture.
5. Au premier lancement, activez le mode développeur (Réglages, Confidentialité et sécurité) et faites confiance à votre compte (Réglages, Général, VPN et gestion de l'appareil).

Avec un compte Apple gratuit, l'application cesse de s'ouvrir après 7 jours. Relancez-la depuis Xcode pour la réactiver.

## Accès à YouTube et à Facebook

Sans ces accès, l'application diffuse avec une adresse et une clé collées à la main. Les réglages sont dans `DiffusionVolley/Plateformes/PlatformAccess.swift`.

- **YouTube** : dans Google Cloud, un projet avec « YouTube Data API v3 » activée et un identifiant client OAuth de type iOS pour `app.diffusionvolley.ios`. Cet identifiant est public et va dans `googleClientID`.
- **Facebook** : une application Meta avec la connexion Facebook. Son identifiant et son secret vont dans les secrets de Base44 (`FACEBOOK_APP_ID`, `FACEBOOK_APP_SECRET`), jamais ici. Adresse de retour : `https://diffusion-volleyball-ffe17fea.base44.app/api/public-routes/facebook-retour`.

Les jetons des comptes connectés restent dans le trousseau de l'iPhone.

## Organisation du code

- `DiffusionCore` : règles du pointage, modèles, accès à Base44 et file d'envoi des points. Se teste sans iPhone avec `swift test --package-path DiffusionCore`.
- `DiffusionVolley/Studio` : caméra, tableau dessiné sur l'image, test de connexion et diffusion.
- `DiffusionVolley/TempsForts` : dernières secondes gardées en mémoire, extraits classés par match.
- `DiffusionVolley/Plateformes` : comptes YouTube et Facebook, création et fin des directs.
- `outils/tester.sh` : lance les tests dans un simulateur et diffuse vers un serveur RTMP local. GitHub le fait à chaque envoi de code.
- `DiffusionVolley/Compte` et `DiffusionVolley/Reglages` : connexion et formulaires.

Les règles du pointage existent aussi dans l'application Base44 (`src/lib/volleyball.js`). `DiffusionCoreTests/Ressources/parties.json` contient des parties jouées par cette version ; les tests vérifient que les deux donnent les mêmes résultats.

Même principe pour la taille et l'emplacement du tableau et des commanditaires : `src/lib/layout.js` et `Layout.swift` donnent les mêmes positions, vérifiées avec `dispositions.json`. Les statistiques (`src/lib/stats.js` et `Stats.swift`) sont vérifiées avec les mêmes parties.

Les clés de diffusion ne sont jamais dans ce dépôt.

## Bibliothèques

- [HaishinKit](https://github.com/HaishinKit/HaishinKit.swift), licence BSD à 3 clauses.
- Police [Barlow Condensed](https://github.com/jpt/barlow), licence SIL Open Font (`DiffusionVolley/Polices/OFL.txt`).
