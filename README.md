# 6x0k Space — Jailbreak-Tweak (`dylib`)

Dieser Ordner baut **6x0k Space** als klassischen Jailbreak-Tweak
(`XbTweak.dylib`), der sich in die **offizielle MovieStarPlanet-2-App**
(`com.moviestarplanet.msp2`) einhängt. Die komplette Erweiterung
(`app.js`, `boot.js`, `stub.js`, `seed.js`, `bridge.js`, `d1/d2/d3.json`)
wird unverändert mitgeliefert.

Der Tweak hat **zwei Wege**, damit das Tool in der App landet:

```
1) Hook-Modus
   MSP2-App erstellt einen WKWebView
    └─ Tweak hängt sich vor der Erstellung in die WKWebViewConfiguration
        ├─ bridge.js  (chrome.*-Shim)              document_start
        ├─ xbhook.js  (Host-Prüfung + docId)       document_start
        ├─ seed.js    (Platzhalter, winzig)        document_start
        └─ stub.js    (Token-Capture, winzig)      document_start
             └─ nur auf *.moviestarplanet2.com:
                  boot.js → app.js                 (nativ nachgeladen, pro Dokument)

2) Fallback-Modus
   App nutzt keinen (passenden) WebView (z. B. Unity/nativ)
    └─ schwebender „6x0k"-Button über der App
        └─ öffnet einen eingebauten WKWebView mit vollem Tool
           (Desktop-User-Agent, https://www.moviestarplanet2.com/)
```

Der Hook-Modus ist der eigentliche Sinn des Tweaks. Der Fallback stellt
sicher, dass das Tool auch dann nutzbar bleibt, wenn die App ihre Oberfläche
nativ rendert und gar keinen WebView anlegt.

> Die dylib linkt **nicht** gegen Substrate: Die Hooks laufen über
> Objective-C-Runtime-Swizzling. Dadurch funktioniert dieselbe Binary sowohl
> unter einem Jailbreak (Substrate/ElleKit lädt sie) als auch in einer
> injizierten, entschlüsselten IPA (TrollStore/ESign/Sideloadly).

---

## Voraussetzungen

| Variante | Voraussetzung |
|---|---|
| Jailbreak (rootful) | iOS 14+, jailbroken (unc0ver, checkra1n, Taurine, …) |
| Jailbreak (rootless) | iOS 15+, Dopamine / palera1n rootless / XinaA15 |
| Sideload (ohne Jailbreak) | **entschlüsselte** MSP2-`.ipa`, TrollStore / ESign / Sideloadly |

App Store-IPAs sind FairPlay-verschlüsselt. Ohne Entschlüsselung lässt sich
die Binary nicht patchen — der Inject-Schritt scheitert dann.

---

## Bauen

### GitHub Actions (empfohlen)

1. Repository auf GitHub pushen.
2. **Actions → „Build Tweak" → Run workflow**.
3. Artefakte herunterladen:
   - `6x0k-space-tweak-rootful` → `com.6x0k.xbtweak_*.deb` + `XbTweak.dylib`
   - `6x0k-space-tweak-rootless` → rootless `.deb` für `/var/jb`

Optional im selben Dialog: **`ipa_url`** — direkte URL zu einer *entschlüsselten*
MSP2-`.ipa`. Dann baut der Workflow zusätzlich einen fertigen, sideloadbaren
`.ipa` mit bereits injizierter dylib (`MSP2-XbTweak-ipa`).

Der Workflow baut beide Varianten auf `macos-15` (arm64-Runner) mit Theos.
Der Runner ist nur der Bau-Rechner: das Artefakt ist eine **iOS-arm64**-dylib
für iPhone/iPadOS, keine macOS-Binary.

### Lokal (macOS + Theos)

```bash
brew install ldid dpkg xz
git clone --recursive https://github.com/theos/theos.git "$HOME/theos"
export THEOS="$HOME/theos"
mkdir -p "$THEOS/sdks"
ln -sfn "$(xcrun --sdk iphoneos --show-sdk-path)" "$THEOS/sdks/iPhoneOS.sdk"

cd ios-tweak
make clean package FINALPACKAGE=1                  # rootful
# oder:
make clean package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless
```

Ergebnis: `ios-tweak/packages/com.6x0k.xbtweak_*.deb`.
Die rohe dylib liegt unter `ios-tweak/.theos/obj/**/XbTweak.dylib`.

`XbTweakResources.m` (eingebettete Skripte/Daten, ~2,5 MB) wird beim Build
automatisch mit `python3 tools/gen-embedded.py` erzeugt und ist git-ignoriert.
`python3` muss also vorhanden sein (auf macOS vorinstalliert, im CI vorhanden).

---

## Installieren (Jailbreak)

Welche Datei du brauchst:

| Jailbreak | Variante | Artefakt |
|---|---|---|
| Dopamine, palera1n **rootless**, XinaA15 (iOS 15+) | **rootless** | `6x0k-space-tweak-rootless` |
| unc0ver, checkra1n, Taurine (rootful, iOS 14) | rootful | `6x0k-space-tweak-rootful` |

Bei rootless landet alles unter `/var/jb` — das macht das Paket selbst, du
musst **nichts** zusätzlich angeben.

```bash
# .deb aufs Gerät kopieren, dann per SSH / NewTerm:
dpkg -i com.6x0k.xbtweak_*.deb

# Falls dpkg nicht im PATH ist (rootless):
/var/jb/usr/bin/dpkg -i com.6x0k.xbtweak_*.deb
```

> Nicht `dpkg -i --root=/var/jb …` benutzen. Das Paket enthält bereits
> `/var/jb/...`-Pfade; mit `--root` würdest du nach
> `/var/jb/var/jb/...` installieren.

Alternativ die `.deb` einfach in **Sileo / Zebra / Filza** öffnen.

Danach einmal **respringen** (`sbreload` oder Gerät neu starten), damit
Substrate/ElleKit den Tweak in die App lädt. Beim nächsten Start von MSP2:

- Erstellt die App einen WebView für MSP2 → Tool wird direkt injiziert.
- Sonst erscheint nach ~7 s der eingebaute Web-Client (abschaltbar, siehe
  Einstellungen) und dauerhaft der schwebende „6x0k"-Button.

Prüfen, ob der Tweak geladen wurde:

```bash
# Live-Log (Mac, Gerät per USB):
log stream --device --predicate 'eventMessage CONTAINS "[XbTweak]"'
```

Beim Start muss `[XbTweak] loaded into com.moviestarplanet22.msp2` erscheinen.

### Bundle-ID prüfen

Der Filter steht in `layout/Library/MobileSubstrate/DynamicLibraries/XbTweak.plist`
und enthält beide bekannten IDs:

```xml
Filter = {
    Bundles = (
        "com.moviestarplanet.msp2",
        "com.moviestarplanet22.msp2"
    );
};
```

`com.moviestarplanet22.msp2` ist die ID der aktuellen App-Version (Prozess
`MovieStar2`), `com.moviestarplanet.msp2` die ältere.

Falls deine App-Version eine andere Bundle-ID hat (z. B. nach einem
Sideload-Resign), dort die ID anpassen und neu bauen — oder die dylib direkt
in die IPA injizieren (nächster Abschnitt), dann greift kein Filter.

---

## Ohne Jailbreak: dylib in eine IPA injizieren

Voraussetzung: **entschlüsselte** MSP2-`.ipa` (z. B. per TrollDecrypt /
iDecrypt auf einem Jailbreak-Gerät erzeugt).

```bash
cd ios-tweak
chmod +x tools/inject-ipa.sh
./tools/inject-ipa.sh MovieStarPlanet2-decrypted.ipa XbTweak.dylib MSP2-XbTweak.ipa
```

Das Skript:

1. entpackt die IPA,
2. kopiert `XbTweak.dylib` nach `Payload/*.app/Frameworks/`,
3. kopiert die Skripte nach `Payload/*.app/XbTweak/` (dort findet der Tweak
   sie auch ohne Jailbreak-Pfad),
4. fügt den Load-Command `@executable_path/Frameworks/XbTweak.dylib` ein,
5. signiert mit `ldid` (vorhandene Entitlements der App werden übernommen),
6. packt die neue IPA.

Benötigt `insert_dylib` (oder `optool`):
<https://github.com/Tyilo/insert_dylib/releases>

Fehlen beide, nutzt das Skript den portablen Fallback über **LIEF** (läuft auch
auf Linux/WSL) — dafür genügt:

```bash
python3 -m pip install lief
# dann:
python3 tools/add-load-command.py Payload/MSP2.app/MSP2 \
    @executable_path/Frameworks/XbTweak.dylib
```

Alternativ komplett ohne eigenen Rechner: den Workflow mit `ipa_url` starten
(siehe oben) — er erledigt Download, Injection und Signierung. Die URL muss
öffentlich erreichbar sein (z. B. ein Release-Asset) und auf eine bereits
**entschlüsselte** IPA zeigen.

Anschließend mit **TrollStore**, **ESign** oder **Sideloadly** installieren.
Bei Sideloadly/ESign wird die App beim Signieren neu signiert; die injizierte
dylib bleibt erhalten.

> Hinweis: Auf einem nicht-jailbroken Gerät gibt es kein Substrate. Die dylib
> wird über den Load-Command geladen — das funktioniert nur mit einer
> entschlüsselten und korrekt signierten IPA. Sie linkt bewusst **nicht** gegen
> Substrate und nutzt Runtime-Swizzling, damit sie auch dort läuft.

### Sideloadly / ESign (dylib direkt injizieren)

Der Tweak ist **self-contained**: `app.js`, `boot.js`, `stub.js`, `seed.js`,
`bridge.js`, `xbhook.js` und `d1/d2/d3.json` sind komprimiert in
`XbTweak.dylib` eingebettet. Es müssen also **keine** Begleitdateien in die App
kopiert werden.

In Sideloadly:

1. Entschlüsselte MSP2-`.ipa` laden.
2. **Advanced Options → Tweak Injection → „Inject dylibs/frameworks"** anhaken.
3. **Nur `XbTweak.dylib`** hinzufügen — **nicht** zusätzlich die `.deb`.
   Sonst erscheint `Failed to prepare dylibs to inject: Duplicated name
   XbTweak.dylib`, weil Sideloadly die Dylib aus der `.deb` extrahiert und sie
   dadurch zweimal in der Liste steht.
4. **Cydia Substrate** und **Substitute** können aus bleiben: Der Tweak hookt
   über die Objective-C-Runtime und braucht keinen Substrate-Loader.
5. Starten.

Bei ESign/TrollStore genauso: nur die `.dylib` injizieren.

Die `.deb` ist ausschließlich für Jailbreaks gedacht — dort kommen zusätzlich
die Dateien unter `/var/jb/Library/Application Support/XbTweak` aufs Gerät
(Dateien auf der Platte haben Vorrang vor den eingebetteten Kopien).

---

## Diagnose (Absturz / „Tool öffnet nicht")

Der Tweak führt ein Log, das einen Absturz **überlebt**:

```
NSTemporaryDirectory()/XbTweak.log        aktuelle Sitzung
NSTemporaryDirectory()/XbTweak.prev.log   letzter Start
```

Jeder größere Schritt hat einen Marker, z. B.:

```
STAGE constructor loaded into com.moviestarplanet.msp2 (MSP2)
STAGE swizzle WKWebView=yes original=0x...
STAGE overlay:installed button at {343, 756}
STAGE webclient:open presenting from UnityViewController in UIWindow
STAGE webclient:viewDidLoad begin
STAGE webclient:webview created <WKWebView: 0x...>
STAGE webclient:load requesting https://www.moviestarplanet2.com/
STAGE webclient:nav-start https://www.moviestarplanet2.com/
STAGE bridge:attach configuration 0x... (4 user scripts)
STAGE webclient:nav-finish ...
```

**Log ansehen:** den „6x0k"-Button **lange drücken** (0,6 s). Der Dialog zeigt
diesen und den letzten Start; **„Kopieren"** legt alles in die Zwischenablage
(und damit z. B. in den Chat hier).

Derselbe Long-Press-Dialog schaltet den **Diagnose-Modus** um
(„Tool im Client: AN → ausschalten"): dann lädt der eingebaute Web-Client
**ohne** Tweak-Skripte. Stürzt die App damit nicht mehr ab, liegt es am Tool;
stürzt sie weiter ab, liegt es an WKWebView selbst. (Der Schalter liegt in den
`NSUserDefaults` und funktioniert auch bei Sideload ohne Jailbreak.)

Absturzschutz:

- ObjC-Exceptions in Hooks, Bridge-Handlern und beim Präsentieren werden
  abgefangen und geloggt, statt die App zu beenden.
- Ist der letzte Start mit offenem Web-Client gestorben, bleibt der Auto-Open
  für den nächsten Start aus (kein Crash-Loop beim Start). Der Button
  funktioniert weiterhin.
- Der Web-Content-Prozess wird nach 2 Abstürzen nicht mehr automatisch neu
  geladen.
- **Alte UI trotz neuem Build?** Im Log steht bei der Injektion
  `STAGE js:app … design=NEW|OLD` (mit Byte-Größe). `OLD` heißt: Es lief eine
  alte `app.js` — entweder ist der Embed veraltet (im Repo muss
  `layout/.../XbTweak/app.js` die neue sein; eine alte
  `XbTweakResources.m` darf **nicht** mitcommittet werden, sie wird generiert)
  oder eine Datei auf dem Gerät gewinnt gegen den Embed (`… from disk … takes
  precedence`-Zeile im Log; dann hilft nur frisch installieren bzw. die alte
  Datei im Bundle/`/var/jb` löschen). Aktuell neu (v1.11.0, mit eingebauten
  PNG-Gruß-Icons): 10.069.260 Bytes.

Wenn die App trotzdem **hart** abstürzt (SIGSEGV/Jetsam) und das Log im letzten
Schritt endet, ist der iOS-Crashreport die zweite Quelle:
**Einstellungen → Datenschutz & Sicherheit → Analyse & Verbesserungen →
Analysedaten** → Eintrag `MSP2-…` bzw. `…-…-….ips`. Die Zeilen
`Exception Type`, `Termination Reason` und der oberste Frame des Threads, der
abgestürzt ist (`Thread 0 Crashed`), reichen zur Einordnung.

---

## Einstellungen

Optionale Präferenzdatei (wird beim App-Start gelesen):

```
/var/mobile/Library/Preferences/com.6x0k.xbtweak.plist
```

Der Pfad ist bei rootful und rootless identisch (er liegt außerhalb des
`/var/jb`-Präfixes).

| Key | Typ | Default | Bedeutung |
|---|---|---|---|
| `AutoOpen` | Bool | `YES` | Fallback-Web-Client automatisch öffnen, wenn kein MSP2-WebView injiziert wurde (nach einem Absturz mit offenem Client automatisch für den nächsten Start aus) |
| `AutoOpenDelay` | Number | `7` | Sekunden bis zum Auto-Open |
| `ShowButton` | Bool | `YES` | Schwebenden „6x0k"-Button anzeigen |
| `HomeURL` | String | `https://www.moviestarplanet2.com/` | Start-URL des Fallback-Clients |
| `NoToolInClient` | Bool | `NO` | Fallback-Client **ohne** Tool-Skripte laden (Diagnose; auch per Long-Press umschaltbar) |
| `DefaultPanelBackground` | Bool | `YES` | `xmas-card-bg.jpg` einmalig als Panel-Hintergrund setzen, wenn der Nutzer noch keinen eigenen gewählt hat (entfernbar in den Tool-Einstellungen; wird danach nicht erneut gesetzt) |

Beispiel:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>AutoOpen</key>
    <false/>
    <key>ShowButton</key>
    <true/>
</dict>
</plist>
```

Bei Sideload-Builds kann dieselbe Präferenzdatei als `XbTweak.plist` in den
App-Bundle gelegt werden (das Inject-Skript macht das nicht automatisch, damit
der Auto-Open nicht ungefragt greift).

Der Button ist **verschiebbar**; die Position wird in den `NSUserDefaults`
gespeichert. **Einmal tippen** öffnet das Tool (Fallback-Client), **nochmal
tippen** schließt es wieder — der Button zeigt dann ein „✕" statt „6x0k".
Der Kreis hat einen modernen Gradient-/Glow-Look mit pulsierendem Ring
(ruhig, während das Tool offen ist). Die Kopfleiste des Clients („6x0k Space")
ist halbtransparent (Blur) statt schwarz-opak; die Seite läuft darunter weiter.

---

## Architektur / Dateien

| Datei | Aufgabe |
|---|---|
| `Tweak.m` | Runtime-Swizzling (ohne Substrate): `WKWebView -initWithFrame:configuration:`, `WKWebView -initWithCoder:`, Legacy-`UIWebView`; Konstruktor |
| `XbTweakBridge.m` | Native Gegenseite von `bg.js` (Datenpakete, Clipboard, Alarme, Input, Injection) |
| `XbTweakController.m` | Overlay-Button (draggable, eigener Passthrough-`UIWindow`) + Auto-Open + Log-Ansicht (Long-Press) |
| `XbTweakWebViewController.m` | Eingebauter MSP2-Web-Client (WKWebView, Desktop-UA) |
| `XbTweakCommon.m` | Ressourcenpfade (rootful/rootless/App-Bundle), Prefs, Logging (crash-fest), UI-Helfer |
| `XbTweakResources.h` | API für die eingebetteten Skripte/Datenpakete |
| `XbTweakResources.m` | **generiert** von `tools/gen-embedded.py` (git-ignored) |
| `layout/.../XbTweak.plist` | Substrate-Filter (`com.moviestarplanet.msp2`, `com.moviestarplanet22.msp2`) |
| `layout/Library/Application Support/XbTweak/` | `bridge.js`, `xbhook.js`, `seed.js`, `stub.js`, `boot.js`, `app.js`, `d1/d2/d3.json`, `xmas-card-bg.jpg` |
| `control` | Debian-Metadaten |
| `tools/inject-ipa.sh` | dylib + Skripte in eine entschlüsselte IPA injizieren |
| `tools/add-load-command.py` | Portabler `insert_dylib`-Ersatz (LIEF, macOS/Linux/Windows) |
| `tools/gen-embedded.py` | Backt `app.js`/`d1-d3.json` komprimiert in `XbTweakResources.m` ein |

### Nachrichtenfluss

```
JS (bridge.js)  →  window.webkit.messageHandlers.xbBridge
                    { kind:"sendMessage", id, msg:{type:"xb:catalog"} }
                →  XbTweakBridge
                →  window.__xbBridgeResolve(id, result)
```

Unterstützt werden exakt die Handler aus `bg.js`:
`xb:boot`, `xb:pack`, `xb:catalog`, `xb:home`, `xb:prefetch`, `xb:input`,
`xb:injectMain`, `xb-clipboard-write`, `xbAgSchedule`, `xbAgClear`.
Credential-/Session-/Telemetrie-Handler gibt es bewusst **nicht**.

---

## Grenzen

- **CDP-Klicks:** `bg.js` nutzt `chrome.debugger`, um echte Mausklicks per
  Koordinate zu senden. Das existiert auf iOS nicht. Der Tweak nutzt
  `document.elementFromPoint` + synthetische Mouse-Events — funktioniert für
  DOM-Elemente, **nicht** für Canvas/WebGL-Spielinhalte.
- **Native/Unity-Apps:** Rendert MSP2 seine Oberfläche nativ, kann kein
  JavaScript injiziert werden. Dann greift der Fallback-Web-Client (Button /
  Auto-Open). Das ist kein Fehler des Tweaks, sondern eine Grenze von iOS.
- **`UIWebView`:** nur Best-Effort. Dort gibt es keine `WKScriptMessageHandler`,
  also keine native Datenpaket-Brücke.
- **FairPlay:** App-Store-IPAs sind verschlüsselt; Injection benötigt eine
  entschlüsselte IPA.
- **WebView aus Storyboard/NIB:** Die Konfiguration ist beim Hook bereits
  kopiert; dort ist keine Pre-Load-Injection möglich. Der Fallback-Button
  bleibt verfügbar.

---

## Deinstallation

```bash
dpkg -r com.6x0k.xbtweak
# danach respringen
```

Die Skripte unter `/Library/Application Support/XbTweak` werden mit entfernt.

---

## Debugging

```bash
# Tweak-Log
log stream --device --predicate 'eventMessage CONTAINS "[XbTweak]"'

# Prüfen, ob Substrate die dylib geladen hat
ls -l /Library/MobileSubstrate/DynamicLibraries/XbTweak.*
# rootless: /var/jb/Library/MobileSubstrate/DynamicLibraries/

# Ressourcen
ls -l "/Library/Application Support/XbTweak"
# rootless: /var/jb/Library/Application Support/XbTweak
```

Falls der App-Sandbox den Zugriff auf `/Library/Application Support/XbTweak`
verweigert, findet der Tweak die Skripte ersatzweise im eigenen Container:

```
/var/mobile/Containers/Data/Application/<UUID>/Library/Application Support/XbTweak
/var/mobile/Containers/Data/Application/<UUID>/Documents/XbTweak
```

Häufige Ursachen:

| Symptom | Ursache |
|---|---|
| Kein `[XbTweak] loaded …` im Log | Filter-Bundle-ID falsch, kein Respring, dylib nicht installiert |
| Button erscheint, Tool fehlt | Skripte fehlen unter `Application Support/XbTweak` oder im App-Bundle |
| Tool läuft, aber Daten fehlen | `d1/d2/d3.json` nicht am erwarteten Pfad |
| Web-Client öffnet nicht | Auto-Open aus, App im Hintergrund, oder Präsentation von einem Alert blockiert |
| Login-Captcha/Token fehlt | Seite wurde nicht neu geladen — Fallback-Client neu öffnen |
