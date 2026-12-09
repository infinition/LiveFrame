<div align="center">

<img src=".github/liveframe.png" alt="LiveFrame" width="160">

# LiveFrame

**Interactive, battery-friendly desktop photo widgets for macOS. Exact native widget sizes, Apple Photos albums and local folders, Live Photo looping on hover, optional video playback on hover, two-finger trackpad swiping, and custom rotation schedules.**

[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
[![CI](https://github.com/infinition/LiveFrame/actions/workflows/ci.yml/badge.svg)](https://github.com/infinition/LiveFrame/actions/workflows/ci.yml)
[![Release](https://github.com/infinition/LiveFrame/releases/latest)](https://github.com/infinition/LiveFrame/releases)

[English](#english) | [Français](#francais)

</div>

---

<a name="english"></a>

## English

macOS desktop photo widgets are static by design because WidgetKit restricts hover tracking, trackpad gestures, and live video playback. LiveFrame recreates the exact look, proportions, and desktop-layer placement of native macOS photo widgets in a lightweight Swift and AppKit application, while adding interactive playback and navigation without sacrificing battery life.

Widgets sit directly on the Desktop behind normal windows, stay across Spaces without appearing in Cmd+Tab, and stay at near-zero CPU usage when idle.

<div align="center">
<img src="docs/screenshots/settings_widget.png" alt="LiveFrame widget settings" width="840">
</div>

<p align="center"><i>Per-widget configuration: native macOS sizes, Apple Photos album picker, hover playback, two-finger swipe navigation, and custom rotation schedules.</i></p>

<img width="1189" height="1091" alt="image" src="https://github.com/user-attachments/assets/f7bbb2a7-7ce2-4d9a-9a15-7668d523230f" />


### Features

- **Exact macOS widget sizes, adaptive aspect ratio, and free resize**: Small (`170 x 170` pt), Medium (`364 x 170` pt), Large (`364 x 376` pt), Extra Large (`752 x 376` pt), plus a **Custom (Resizable)** mode (drag any edge or corner directly on the desktop) and an **Adapt frame to photo aspect ratio** option that morphs the frame between portrait and landscape shots without cropping.
- **Multiple independent widgets**: place as many desktop widgets as needed, each with its own size, album or folder, frequency, and appearance.
- **Apple Photos and local folders**: browse Smart Albums, User Albums, and Shared Albums directly through PhotoKit (with live sync when an album changes), or select any local folder (supporting images, paired `.heic`/`.jpg` + `.mov` Live Photos, and videos).
- **Live Photo looping on hover**: displays a crisp downsampled still image at rest, then plays the paired Live Photo video in a seamless hardware-decoded loop for as long as the cursor stays over the widget.
- **Optional videos**: opt in per widget to include videos in rotation. Videos display their first-frame thumbnail at rest and play on hover (looping or once, muted by default with optional audio).
- **Two-finger trackpad swipe and pinch-to-zoom on hover**: swipe left or right with two fingers to switch photos, and pinch directly on any widget to zoom in (up to 4x, preserved on pinned photos, automatically reset to 1:1 when the photo changes). Includes optional direction inversion and hideable hover arrows.
- **Full-height click preview**: single-click any widget to open a full-height lightbox preview of the photo, Live Photo (looping), or video, complete with smooth slide swipe transitions and pinch-to-zoom. Click again, click outside, or press Escape to dismiss immediately and release all preview memory.
- **Flexible photo rotation**: interactive slider and menu (plus right-click widget menu) covering Manual only, 10s, 30s, 1m, 5m, 15m, 30m, 1h, 3h, 6h, 12h, 24h, or a custom interval in minutes. Supports non-repeating Fisher-Yates shuffle, newest first, oldest first, or album order.
- **Desktop integration**: native right-click context menu on every widget (instant resize, bottom-left/bottom-right adaptive anchor, change frequency, pin current photo, hide photo locally without deleting it from Photos, lock position, hide resize icon or arrows, reveal directly in Apple Photos or Finder), per-display multi-monitor memory (remembers assigned monitor and relative position on plug/unplug), optional macOS-style monochrome or subtle dimming when inactive, Launch at Login (`SMAppService`), and full English / French interface.

### Battery and Resource Efficiency

LiveFrame is built with CoreAnimation (`CALayer`) and on-demand `AVFoundation` teardown to behave like a native system widget at rest:

| Mechanism | Behavior |
| :--- | :--- |
| **Idle video pipeline** | Zero `AVPlayer` instances and zero VideoToolbox decoders kept in memory when not hovering. |
| **Hover activation delay** | Configurable dwell delay (default `180 ms`) prevents video decoding when briefly moving the cursor across the desktop. |
| **Lazy PhotoKit access** | Uses `PHFetchResult` lazily with integer index playlists so even 100,000+ photo libraries open in milliseconds without faulting assets into RAM. |
| **Exact-size thumbnails** | Images are decoded at `widgetSize x backingScaleFactor` rather than full camera resolution, backed by a bounded `32 MB` cache. |
| **Coalesced timers** | No polling loops. A single rotation timer with generous tolerance (`10%`, up to `60 s`) lets macOS App Nap coalesce wakeups. |
| **Occlusion and sleep pause** | Automatically pauses rotation and stops playback when covered by other windows, when displays sleep, or when the Mac is locked. |
| **Low Power Mode and battery** | Respects macOS Low Power Mode automatically and optionally disables hover video playback on battery power. |
| **Display sleep safety** | Explicitly disables `preventsDisplaySleepDuringVideoPlayback` so a resting cursor never keeps the screen awake. |

<div align="center">
<img src="docs/screenshots/settings_efficiency.png" alt="LiveFrame efficiency and live resource telemetry" width="840">
</div>

<p align="center"><i>Battery and efficiency settings alongside live resource telemetry showing zero active video decoders at rest.</i></p>

### Installation (macOS 14+)

1. Download the latest `LiveFrame-x.y.z-macos-arm64.dmg` (or `.zip`) from the [Releases](https://github.com/infinition/LiveFrame/releases) page.
2. Drag `LiveFrame.app` into `/Applications`.
3. Because open-source release builds are ad-hoc signed without a paid Apple Developer certificate, clear the macOS quarantine attribute once in Terminal:
   ```bash
   xattr -cr /Applications/LiveFrame.app
   ```
4. Launch `LiveFrame.app`. Grant read-only access to Apple Photos when prompted, or select a local folder in Settings.

If you update to a newer build and macOS asks for Photos access again, you can reset the permission entry with:

```bash
tccutil reset Photos com.infinition.LiveFrame
```

### Build from source

Requires macOS 14+ and Xcode Command Line Tools (`swift` 6+).

```bash
git clone https://github.com/infinition/LiveFrame.git
cd LiveFrame
swift test
./scripts/build_app.sh --install
open /Applications/LiveFrame.app
```

To package a distributable `.dmg`, `.zip`, and SHA-256 checksums:

```bash
./scripts/build_app.sh --dmg
```

### Architecture

- `Sources/LiveFrameCore/Models`: widget configuration, exact Apple WidgetKit dimensions, media metadata, and album summaries.
- `Sources/LiveFrameCore/Media`: `PhotoLibraryService` (PhotoKit read-only access, Live Photo paired video export, live album observer), `FolderMediaService`, `MediaPlaylist`, and bounded `ThumbnailCache`.
- `Sources/LiveFrameCore/Engine`: `SwipeDetector` (two-finger trackpad gesture state machine), `PowerMonitor` (sleep, screen lock, Low Power Mode, battery, desktop focus), `WidgetController`, and `AppCoordinator`.
- `Sources/LiveFrameCore/UI`: `DesktopWidgetWindow` (non-activating desktop-level panel), `DesktopWidgetView` (CoreAnimation renderer with on-demand `AVPlayerLayer`), `MenuBarController`, and SwiftUI `SettingsWindowView`.
- `locales/`: externalized `en.json` and `fr.json` translation tables.

### Legal Notice

LiveFrame is an independent open-source project licensed under the [MIT License](LICENSE). It is not affiliated with, endorsed by, or sponsored by Apple Inc. macOS, Apple Photos, and Live Photos are trademarks of Apple Inc.

---

<a name="francais"></a>

## Français

Les widgets photo natifs du bureau macOS sont volontairement statiques car WidgetKit bloque le survol, les gestes trackpad et la lecture video. LiveFrame reproduit exactement le format, l'apparence et le placement sur le bureau des widgets photo macOS dans une application native Swift et AppKit legere, tout en ajoutant l'interactivite sans penaliser la batterie.

Les widgets restent poses directement sur le bureau derriere vos fenetres habituelles, suivent vos espaces sans apparaitre dans Cmd+Tab, et maintiennent une consommation CPU quasi nulle au repos.

### Fonctionnalites

- **Tailles macOS exactes, format adaptatif et redimensionnement libre** : Petit (`170 x 170` pt), Moyen (`364 x 170` pt), Grand (`364 x 376` pt), Tres grand (`752 x 376` pt), mode **Personnalise (redimensionnable)** directement depuis les bords ou coins sur le bureau, et option **Adapter le cadre au format de la photo** pour passer automatiquement du portrait au paysage sans recadrer.
- **Multi-widgets independants** : ajoutez autant de widgets que souhaite, chacun avec sa taille, son album ou dossier, sa frequence et ses reglages.
- **Apple Photos et dossiers locaux** : selectionnez vos albums intelligents, albums personnels ou albums partages via PhotoKit (avec mise a jour automatique si l'album change), ou un dossier local (photos, Live Photos paires `.heic`/`.jpg` + `.mov`, et videos).
- **Live Photos en boucle au survol** : affiche une miniature nette au repos, puis lance la video Live Photo en boucle fluide (decodage materiel) tant que le curseur reste sur le widget.
- **Videos en option** : choisissez par widget d'inclure ou non les videos. Au repos, seule la premiere image miniature est affichee ; au survol, la video se declenche (en boucle ou une fois, muette par defaut avec option audio).
- **Balayage 2 doigts et pincement zoom au survol** : balayez a gauche ou a droite avec deux doigts pour changer de photo, et pincez directement sur le widget pour zoomer jusqu'a 4x (conserve sur les photos epinglees, reinitialise en 1:1 au changement de photo). Sens inversable et fleches de navigation masquables.
- **Apercu plein ecran en hauteur au clic** : un simple clic sur le widget ouvre un apercu de la photo, Live Photo (en boucle) ou video sur toute la hauteur disponible de l'ecran, avec transitions fluides au balayage et pincement zoom. Cliquez a nouveau, cliquez a l'exterieur ou appuyez sur Echap pour fermer et liberer immediatement la memoire.
- **Frequence de changement reglable** : curseur interactif, menu des Reglages et clic droit sur le widget (Manuel uniquement, 10 s, 30 s, 1 min, 5 min, 15 min, 30 min, 1 h, 3 h, 6 h, 12 h, 24 h ou intervalle personnalise en minutes). Ordre aleatoire sans repetition, plus recentes, plus anciennes ou ordre de l'album.
- **Integration bureau macOS** : menu contextuel au clic droit sur chaque widget (changement de taille, ancrage bas gauche/droit, frequence de changement, epingler la photo en cours, masquer localement sans supprimer de Photos, verrouiller la position, masquer l'icone d'agrandissement ou les fleches, ouvrir directement sur la photo dans Apple Photos ou Finder), memorisation par moniteur en multi-ecrans (avec option de masquage quand l'ecran externe est debranche), mode monochrome ou attenuation optionnelle quand le bureau est inactif, lancement a l'ouverture de session (`SMAppService`), interface complete en francais et en anglais.

### Efficacite energetique et ressources

LiveFrame repose sur CoreAnimation (`CALayer`) et une allocation video strictement a la demande pour rester aussi sobre que le widget natif :

| Mecanisme | Comportement |
| :--- | :--- |
| **Pipeline video au repos** | Zero instance `AVPlayer` et zero decodeur VideoToolbox en memoire hors survol. |
| **Delai de declenchement au survol** | Delai reglable (`180 ms` par defaut) evitant tout decodage video lors d'un simple passage du curseur. |
| **Acces PhotoKit paresseux** | Utilise `PHFetchResult` a la demande par indices afin qu'une phototheque de 100 000+ photos s'ouvre en quelques millisecondes sans charger les objets en RAM. |
| **Miniatures a la taille exacte** | Decodage a `tailleWidget x echelleRetina` au lieu de la photo pleine definition, avec cache borne a `32 Mo`. |
| **Timers coalesces** | Aucune boucle de sondage. Un seul timer de rotation avec tolerance (`10%`, jusqu'a `60 s`) compatible App Nap. |
| **Pause sur masquage et veille** | Pause automatique de la rotation et arret video si le widget est recouvert par une fenetre, ecran en veille ou verrouille. |
| **Mode economie d'energie et batterie** | Respecte le mode economie d'energie macOS et permet de desactiver la video au survol sur batterie. |
| **Veille ecran preservee** | `preventsDisplaySleepDuringVideoPlayback` desactive afin qu'un curseur oublie sur un widget n'empeche jamais la mise en veille. |

### Installation (macOS 14+)

1. Telechargez `LiveFrame-x.y.z-macos-arm64.dmg` (ou `.zip`) depuis la page [Releases](https://github.com/infinition/LiveFrame/releases).
2. Glissez `LiveFrame.app` dans `/Applications`.
3. L'application open source etant signee en ad-hoc sans certificat Apple Developer payant, retirez l'attribut de quarantaine macOS une seule fois dans le Terminal :
   ```bash
   xattr -cr /Applications/LiveFrame.app
   ```
4. Lancez `LiveFrame.app`, autorisez l'acces en lecture seule a Apple Photos ou choisissez un dossier local dans les Reglages.

Apres une mise a jour, si macOS redemande l'autorisation Photos, reinitialisez-la avec :

```bash
tccutil reset Photos com.infinition.LiveFrame
```

### Compiler depuis les sources

Necessite macOS 14+ et les outils en ligne de commande Xcode (`swift` 6+).

```bash
git clone https://github.com/infinition/LiveFrame.git
cd LiveFrame
swift test
./scripts/build_app.sh --install
open /Applications/LiveFrame.app
```

Pour generer egalement le `.dmg`, le `.zip` et les sommes SHA-256 :

```bash
./scripts/build_app.sh --dmg
```

### Mention legale

LiveFrame est un projet open source independant distribue sous [licence MIT](LICENSE). Il n'est ni affilie, ni approuve, ni sponsorise par Apple Inc. macOS, Apple Photos et Live Photos sont des marques deposees d'Apple Inc.
