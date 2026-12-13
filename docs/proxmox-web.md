# Proxmox via de interne URL

De beheerinterface staat op <https://proxmox.example.invalid/>. HTTP wordt naar
HTTPS doorgestuurd. De link op Homepage gebruikt dit adres.

## Verbinding en vertrouwen

Pi-hole wijst `proxmox.example.invalid` naar de bestaande webproxy
`192.0.2.111`. Caddy stuurt de verbinding via HTTPS door naar
`192.0.2.100:8006`. De frontend gebruikt de bestaande example-net-CA en Caddy
vernieuwt het servercertificaat automatisch.

De backendverbinding controleert het IP-adres en de openbare Proxmox-cluster-CA
in `hosts/virtual/proxy/proxmox-ca.crt`. Deze CA is via de geauthenticeerde
beheerverbinding uit `/etc/pve/pve-root-ca.pem` opgehaald en tegen het bestaande
servercertificaat gecontroleerd. De backend kan hierdoor een nieuw
nodecertificaat krijgen zonder dat de proxy aan de oude leaf vastzit. Bij
vervanging van de cluster-CA moet dit openbare bestand worden bijgewerkt. De
privésleutel van de cluster-CA blijft op Proxmox.

Proxmox blijft de accounts, aanmelding en rechten controleren. Een nieuwe
hostnaam krijgt een eigen browseraanmelding. Caddy ondersteunt de WebSockets van
de console en stuurt uploads en console-uitvoer door zonder buffering.
Accesslogging op deze ingang is uitgeschakeld, omdat console-URL's tijdelijke
authenticatietickets bevatten. De normale Proxmox-audit blijft op de host.

Het directe adres <https://192.0.2.100:8006/> blijft beschikbaar voor beheer
en herstel. De bestaande OpenTofu- en onderhoudsroutes blijven dat IP gebruiken.

## Vanaf Wodan

Wodan bevindt zich op `198.51.100.62` achter `198.51.100.1`. De bestaande verbinding
bereikt de webproxy op `192.0.2.111`; er is geen extra portforward nodig.
Wodan gebruikt de DNS-server van zijn router. Die moet het lokale record van
Pi-hole overnemen:

```text
192.0.2.111 proxmox.example.invalid
```

Controleer op Wodan:

```bash
getent ahostsv4 proxmox.example.invalid
curl --fail --cacert certs/forgejo-ca.crt https://proxmox.example.invalid/
```

Apparaten hebben het bestaande [example-net-certificaatvertrouwen](internal-pki.md)
nodig. Test na een wijziging ook een echte aangemelde consoleverbinding.

## Beheer vanaf de terminal

De zes persoonlijke profielen installeren
[cv4pve-cli](https://corsinvest.github.io/cv4pve-cli/) als `cv4pve-cli` en
`pve`, zonder account of token. De CLI gebruikt de API, niet SSH. Controleer de
installatie zonder servertoegang:

```bash
pve --version
pve get nodes --dry-run
```

Gebruik voor de webproxy `proxmox.example.invalid:443` als host, niet de
standaardpoort 8006. Houd certificaatcontrole aan. Gebruik per apparaat een
afzonderlijk, intrekbaar token met vervaldatum en begin met `PVEAuditor`. Beperk
het bereik tot de benodigde resources. Geef bij gescheiden rechten zowel de
gebruiker als het token toegang. Gebruik geen OpenTofu-token.

De wrapper geeft de CLI een eigen thuismap zodat de automatische installatie van
shellaanvulling onze `.bashrc` en `.zshrc` niet wijzigt. De CLI bewaart tokens
en wachtwoorden **onversleuteld** in
`${XDG_STATE_HOME:-$HOME/.local/state}/cv4pve-cli/.cv4pve/cli/config` (0600).
Houd dit bestand buiten Git, Nix en back-ups. Ook `config add` met een
argumentenbestand bewaart het geheim. Controleer de verbinding achteraf met
`pve config verify`; `config add` kan slagen terwijl de verbinding mislukt.

Versie 2.4.0 controleert standaard het certificaat voor de API, maar
[niet voor de afzonderlijke download van het API-schema](https://github.com/Corsinvest/cv4pve-api-dotnet/blob/v9.2.4/src/Corsinvest.ProxmoxVE.Api.Metadata/GeneratorClassApi.cs#L34-L46).
Die download stuurt geen token mee. Vertrouw de aanvulling en tabelweergave
daarom niet blind. Werk de CLI bij met `just pkg-update cv4pve-cli` en
controleer bij een nieuwe versie of deze uitzondering nog bestaat.

## Bijwerken

De ingang staat in `hosts/virtual/proxy/default.nix`; de link staat in
`features/homepage/default.nix`. Werk de proxy vanuit deze repo bij:

```bash
just app-vm-check proxy
just deploy-proxy
```

Het DNS-record wordt op de bestaande Pi-hole-VM beheerd. Verander hiervoor geen
Proxmox-hostnaam, clusterconfiguratie of VM-adressen.
