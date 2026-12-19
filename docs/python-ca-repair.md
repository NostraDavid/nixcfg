# Python-certificaten herstellen na het eMudhra-incident

De configuratie filtert de getroffen roots in de systeembundel op NixOS en
nix-darwin en in de bundel voor standalone Home Manager. De interne CA's van
NixOS blijven in de hostbundel staan.

De losse `pkgs.cacert` volgt de vastgepinde nixpkgs-versie en wordt niet lokaal
gepatcht. Oudere bundels kunnen de getroffen roots nog bevatten. Programma's die
de gefilterde systeembundel niet gebruiken, vereisen daarom een officiële
upstream-update.

Linux en Apple Silicon gebruiken uv en uvx uit de unstable-pin van de flake. De
selectie vereist minimaal 0.13.5 voor de beheerde Python-downloads. Op Intel Mac
levert de CA-overlay de officiële Intel-binary op 0.13.9 totdat de Intel-pin die
versie of een nieuwere levert. Alleen de pakketcontrole voor Intel Macs gebruikt
de laatste ondersteunde reeks 26.05. Loki gebruikt 26.11 op Apple Silicon. Werk
voor een afzonderlijke Intel-update de versie en de tarballhash bij in
[de overlay](../nix/ca-security.nix). Node.js, de globale pip- en
virtualenv-pakketten volgen de vastgepinde nixpkgs-versies. Node 24.22.1 of
nieuwer is nodig voor de officiële beveiligingsfixes. De gebruikerscommando's
`~/.local/bin/python` en `~/.local/bin/python3` gebruiken een kopie van de
bestaande Nix-interpreter. Alleen diens `ensurepip` krijgt de geverifieerde
pip-wheel 26.2.2 wanneer de meegeleverde versie ouder is. Python wordt daarvoor
niet opnieuw gecompileerd. De Python-interpreters voor builds blijven
ongewijzigd. De ingebouwde pip-wheels van het globale `virtualenv`-pakket worden
niet meer lokaal gefilterd; nieuw gemaakte omgevingen kunnen daarom aanvullende
reparatie nodig hebben totdat nixpkgs de officiële update bevat.

## Activeer de configuratie

Voer op iedere machine de normale configuratie-activatie uit:

```bash
just switch
```

Start daarna een nieuwe sessie voor programma's die hun omgevingsvariabelen bij
het starten lezen. Home Manager verwijdert tijdens activatie de getroffen roots
uit bestaande uv-Python-installaties, uv-tools en de `.venv` van deze
configuratierepository. Dit start geen netwerkdownload.

Op macOS filtert de systeemactivatie ook `/etc/ssl/cert.pem`. Apples native
CLI-programma's kunnen dat bestand gebruiken, ook wanneer een omgevingsvariabele
door `sudo` wordt verwijderd. Het herstel bewaart andere certificaten en maakt
een volledige `.before-emudhra`-back-up vóór de eerste wijziging.

`SSL_CERT_FILE`, `NIX_SSL_CERT_FILE`, `REQUESTS_CA_BUNDLE`, `CURL_CA_BUNDLE`,
`GIT_SSL_CAINFO` en `PIP_CERT` verwijzen naar de bijbehorende gefilterde bundel.
`SSL_CERT_DIR` wijst naar een lege Nix-directory, zodat OpenSSL niet alsnog
ongefilterde certificaten uit een andere standaarddirectory toevoegt. Pip en
zijn vendored bundels worden zelf gerepareerd; alleen `PIP_CERT` instellen is
geen afdoende reparatie. De globale optie `legacy-certs` wordt niet gebruikt:
oudere pip-versies herkennen die optie niet.

Alle dotfiles blijven direct naar de live checkout gesymlinked. De uv-dotfile
vereist minimaal 0.13.5; de beheerde `uv`- en `uvx`-launchers leveren die
versie.

De Homepage-service gebruikt eveneens de gefilterde hostbundel. Node gebruikt
daarin expliciet OpenSSL-certificaten. Activeer daarvoor ook de bijgewerkte
configuratie van de betreffende VM.

## Controleer bestaande projectomgevingen

Een configuratie-activatie vernieuwt niet automatisch iedere oude projectvenv.
Controleer vertrouwde omgevingsmappen expliciet. Paden met spaties werken ook:

```bash
just python-ca-audit "$HOME/dev/project/.venv"
just python-ca-repair "$HOME/dev/project/.venv"
just python-ca-audit "$HOME/dev/project/.venv"
```

De audit schrijft niets en geeft een niet-nul exitcode als herstel nodig is. Het
herstel verwijdert alleen de vier roots op basis van hun DER-SHA-256, niet op
basis van een tekstlabel. Het behoudt andere publieke en private CA's,
bestandsrechten en pip-wheelinhoud. Gewijzigde bestanden worden atomair
vervangen; installatie-RECORD's krijgen de nieuwe hashes en groottes.

Het hulpmiddel voert geen pip of Python uit de onderzochte omgeving uit. Het
werkt ook voor oude Python-versies die een recente pip niet ondersteunen. Dit is
een gerichte CA-backport, geen algemene beveiligingsupdate van een oude Python-
of pip-release. Projectcode, dependencyversies en lockfiles veranderen niet.

Nix-storebestanden en symlinks worden niet overschreven. Directorysymlinks
worden niet gevolgd. Een fout of onleesbare map geeft een niet-nul exitcode. Een
tweede uitvoering hoort `Pending: 0; failures: 0` te tonen. De eerste back-ups
worden bij een herhaling niet overschreven.

Vernieuw daarnaast waar mogelijk de uv-runtimebuilds:

```bash
uv python upgrade
```

Dit vervangt geen expliciet vastgezette oude interpreter in iedere venv. Houd
pip en certifi in project-lockfiles actueel, zodat een herbouw geen oude bundels
terugbrengt. Controleer afzonderlijke containerimages en applicatiebundels bij
hun eigen updateproces; een hostactivatie wijzigt die images niet.

## Voer de regressietest uit

```bash
just certificate-trust-check
```

De Nix-check gebruikt het vaste officiële archief met veertien getroffen ketens,
inclusief Sectigo-cross-signs en twee ketens zonder Certificate Transparency. De
oorspronkelijke oude bundel moet ze accepteren, en de gerepareerde en beheerde
bundels moeten ze weigeren. De test gebruikt een vast verificatietijdstip voor
deze fixtures, zodat verlopen testcertificaten geen schijnbescherming geven.

De check onderzoekt ook `ensurepip`, een nieuwe `venv`, normale interne trust,
herstelmetadata, een onderbroken back-up en herhaalde uitvoering. Ze controleert
de werkelijke truststore-context van die pip en bewaakt dat de CA-overlay de
bouwinterpreter en Rust-toolchain niet verandert. De Node-check wordt
overgeslagen zolang de vastgepinde versie ouder is dan 24.22.1. De
pre-commithook voert de check uit bij relevante wijzigingen.

Het [bronnenonderzoek](emudhra-ca-incident-research.md) bevat de oorspronkelijke
bevindingen, upstream-adviezen en de grenzen van de lokale inventarisatie.
