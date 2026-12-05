# Richt Woodpecker in op een eigen VM

Gebruik VM 116, `prd-svc-woodpecker-01`, met 4 cores, 8 GiB RAM, een systeemdisk
van 16 GiB en een datadisk van 64 GiB. De
[netwerkconfiguratie](../infra/network/woodpecker.json) legt het VM-adres
(`192.168.2.116`), de publieke naam (`ci.powerlan.empire`) en de TLS-backend
(`woodpecker-backend.powerlan.empire:8443`) vast. Woodpecker zelf luistert op
`127.0.0.1:8000`.

## Maak de VM aan

Maak alleen VM 116 aan via Proxmox' eigen beheer. De hoofdstack `infra/proxmox`
heeft geen actuele state; gebruik die niet voor deze uitrol. Werk vanaf de
beoordeelde Git-revisie van deze uitrol. De Woodpecker-recepten gebruiken de
Git-flake (`.#`); bestanden buiten Git, zoals lokale OpenTofu-state en geheimen,
gaan niet mee naar de Nix-store.

1. Controleer op de Proxmox-node met `pvesh get /cluster/resources --type vm`
   dat ID 116 nergens in het cluster in gebruik is. Lees het VM-adres met
   `just woodpecker-address` en kijk in de DHCP-pool, reserveringen en het
   IP-overzicht of het vrij is. Controleer ook vanaf hetzelfde LAN op een
   ARP-antwoord; stilte alleen bewijst niet dat het adres vrij is. Controleer de
   beschikbare opslag op `local` en `vm_storage_1`.
2. Evalueer de VM-configuratie en bouw het SeaBIOS-image op het werkstation:

   ```bash
   just woodpecker-check
   just woodpecker-image
   ```

3. Upload `nixos.qcow2` uit het getoonde uitvoerpad naar **local → Import** in
   Proxmox als `nixcfg-woodpecker.qcow2`. Voer op de Proxmox-node uit:

   ```bash
   root_image=/var/lib/vz/import/nixcfg-woodpecker.qcow2
   qm create 116 --name prd-svc-woodpecker-01 --cores 4 --cpu host \
     --memory 8192 --ostype l26 --bios seabios --agent enabled=1 \
     --net0 virtio,bridge=vmbr0 --serial0 socket --onboot 1 --protection 1 \
     --virtio0 "vm_storage_1:0,import-from=$root_image,serial=woodpecker-root" \
     --virtio1 vm_storage_1:64,serial=woodpecker-state --boot order=virtio0
   qm config 116
   ```

   Start de VM met `qm start 116`.

4. Controleer de SSH-hostsleutel via de Proxmox-console voordat je die aan
   `known_hosts` toevoegt. Controleer na de eerste start de datadisk:

   ```bash
   findmnt --mountpoint /srv/woodpecker
   lsblk -o NAME,SIZE,SERIAL,FSTYPE,LABEL,MOUNTPOINTS
   ```

De gast initialiseert alleen een volledig lege disk met serienummer
`woodpecker-state`. Een bestaande ext4-disk met het juiste label blijft
behouden; andere inhoud wordt geweigerd. Formatteer bij een fout geen disk
handmatig. Stop en controleer serienummer, label en mount. NixOS voert geen
automatische `fsck` uit op deze datadisk: controleer het bestandssysteem zo
nodig offline, nadat je de identiteit van de disk hebt bevestigd. De datadisk
bevat SQLite, Docker-cache, server- en agentgeheimen en de interne Caddy-CA.

## Publiceer HTTPS en DNS

1. Controleer op de Woodpecker-VM of Caddy draait. Die heeft de OAuth-geheimen
   nog niet nodig. Lees via de Proxmox-console of via SSH met een gecontroleerde
   hostsleutel de SHA-256-vingerafdruk van de publieke backend-CA:

   ```bash
   caddy_ca=/srv/woodpecker/caddy/.local/share/caddy/pki/authorities/local
   sudo openssl x509 -in "$caddy_ca/root.crt" \
     -noout -fingerprint -sha256
   ```

2. Haal alleen die publieke CA op via vertrouwde SSH. Vergelijk op het
   werkstation de vingerafdruk met stap 1. Installeer bij een exacte match het
   certificaat op de proxy, vóór de proxy-uitrol:

   ```bash
   backend_ca=$(mktemp)
   caddy_ca=/srv/woodpecker/caddy/.local/share/caddy/pki/authorities/local
   ssh -o StrictHostKeyChecking=yes david@192.168.2.116 \
     "sudo -n cat $caddy_ca/root.crt" > "$backend_ca"
   openssl x509 -in "$backend_ca" -noout -fingerprint -sha256
   ```

   ```bash
   ssh -o StrictHostKeyChecking=yes david@192.168.2.111 \
     'sudo -n install -o root -g root -m 0644 /dev/stdin \
       /srv/proxy/woodpecker-backend-root.crt' < "$backend_ca"
   rm -- "$backend_ca"
   ```

3. Rol eerst de bijgewerkte certificaatconfiguratie uit en daarna de proxy:

   ```bash
   nixos-rebuild switch --flake .#certs --use-remote-sudo \
     --target-host david@192.168.2.113
   nixos-rebuild switch --flake .#proxy --use-remote-sudo \
     --target-host david@192.168.2.111
   ```

   De proxy bereikt `192.168.2.116:8443` en gebruikt de backendnaam als SNI. Die
   naam heeft geen DNS-record nodig. Beide Caddy-proxy's laten toegangslogging
   uit voor deze route vanwege OAuth-codes en webhook-URL's. De route kan `502`
   teruggeven totdat Woodpecker is gestart.
4. Voeg in [Pi-hole](https://pihole.powerlan.empire/admin/) een lokaal A-record
   toe: `ci.powerlan.empire` → `192.168.2.111`. Controleer met
   `dig @192.168.2.102 ci.powerlan.empire A +short` dat het record naar de proxy
   wijst. Browser, Forgejo en Woodpecker moeten de [interne CA](internal-pki.md)
   vertrouwen.
5. Activeer de bijgewerkte webhookconfiguratie op Forgejo:

   ```bash
   nixos-rebuild switch --flake .#forgejo --use-remote-sudo \
     --target-host david@192.168.2.110
   ```

Gebruik voor deze drie gedeelde VM's de bovenstaande Git-commando's. De
bestaande recepten `just deploy-certs`, `just deploy-proxy` en
`just deploy-forgejo` gebruiken een padflake; voer die recepten alleen uit
vanuit een aparte, schone checkout zonder lokale credentials of
`.tfstate`-bestanden.

## Registreer OAuth en start Woodpecker

Maak via
[Gebruikersinstellingen → Applicaties](https://forgejo.powerlan.empire/user/settings/applications)
een vertrouwelijke OAuth2-applicatie `Woodpecker CI`. Gebruik exact
`https://ci.powerlan.empire/authorize` als redirect-URI. Bewaar de client-ID en
het clientgeheim in de wachtwoordkluis. De app-eigenaar bepaalt niet welke
repo's bereikbaar zijn: Woodpecker krijgt de rechten van het account dat de
aanmelding toestaat.

Controleer op VM 116 dat `/srv/woodpecker` als `ext4` gemount is. Alleen dan:

```bash
sudo install -d -o root -g root -m 0700 /srv/woodpecker/secrets
sudo sh -c 'umask 077; touch /srv/woodpecker/secrets/server.env /srv/woodpecker/secrets/agent.env'
sudo chown root:root /srv/woodpecker/secrets/{server,agent}.env
sudo chmod 0600 /srv/woodpecker/secrets/{server,agent}.env
sudoedit /srv/woodpecker/secrets/server.env /srv/woodpecker/secrets/agent.env
```

Houd echte waarden buiten Git, shellgeschiedenis en procesargumenten.

`/srv/woodpecker/secrets/server.env`:

```ini
WOODPECKER_FORGEJO_CLIENT=<client-ID uit Forgejo>
WOODPECKER_FORGEJO_SECRET=<clientgeheim uit Forgejo>
WOODPECKER_AGENT_SECRET=<willekeurig gedeeld agentgeheim>
```

`/srv/woodpecker/secrets/agent.env`:

```ini
WOODPECKER_AGENT_SECRET=<hetzelfde gedeelde agentgeheim>
```

Genereer het gedeelde agentgeheim met `openssl rand -hex 32` in een vertrouwde
beheersessie en gebruik dezelfde waarde in beide bestanden. Controleer eigenaar
en rechten zonder inhoud af te drukken:

```bash
sudo stat -c '%U:%G %a %n' /srv/woodpecker/secrets{,/server.env,/agent.env}
sudo systemctl restart woodpecker-server woodpecker-agent-local
sudo systemctl is-active woodpecker-server woodpecker-agent-local
curl --fail --silent --show-error --write-out '%{http_code}\n' \
  http://127.0.0.1:8000/healthz
```

De server geeft `204` als SQLite antwoordt. Verwacht ook `204` vanaf het
werkstation via de hele DNS-, TLS- en proxyroute:

```bash
curl --fail --silent --show-error --write-out '%{http_code}\n' \
  --cacert certs/forgejo-ca.crt \
  https://ci.powerlan.empire/healthz
```

## Activeer één pilotrepo

1. Meld aan op `https://ci.powerlan.empire` via Forgejo als `nostradavid`, de
   geconfigureerde Woodpecker-beheerder. Controleer in het beheer dat de lokale
   agent verbonden is. Open registratie staat uit. Geef alleen expliciet gekozen
   gebruikers toegang; hun projectrechten komen uit Forgejo.
2. Activeer alleen een expliciet gekozen privé-pilotrepo waarvan je de
   schrijvers en workflowcode vertrouwt. Houd het project privé. Laat de
   Woodpecker-opties **Trusted** uit en behoud verplichte goedkeuring voor pull
   requests van forks. Verleen niemand CI-toegang alleen om een workflow te
   laten draaien.
3. Commit een kleine `.woodpecker.yaml` naar de gekozen repo. Vervang
   `<pilot-image>` door een vooraf goedgekeurd image met een shell en `base64`
   dat de Docker-daemon kan ophalen. De Woodpecker-agent gebruikt `base64` om de
   stapcommando's te starten.

   ```yaml
   when:
     - event: [push, pull_request]
   steps:
     smoke:
       image: <pilot-image>
       commands:
         - echo pilot-ok
   ```

4. Push een wijziging en open een interne pull request vanuit een vertrouwde
   branch. Controleer bij beide gebeurtenissen in Forgejo de aflevering van de
   Woodpecker-webhook (HTTP 2xx). Controleer daarna in Woodpecker of de juiste
   commit is gekloond en of `pilot-ok` daadwerkelijk in de staplog verschijnt:
   vertrouw niet alleen op de groene status. Controleer ook of Forgejo de
   geslaagde status bij de commit en de pull request toont.

Voer alleen beoordeelde workflows uit. Voor toegang vanuit jobcontainers tot het
privénetwerk zijn Forgejo-HTTPS via de gedeelde proxy en DNS via Pi-hole
voorzien. Een regel voor het proxy-IP begrenst geen hostnamen op die proxy. Het
ophalen van containerimages door de Docker-daemon volgt een ander netwerkpad dan
verkeer vanuit een stap. Ga er daarom niet van uit dat willekeurige images of
stappen die pakketten downloaden, externe diensten aanroepen of extra
Docker-rechten gebruiken zonder aanpassingen werken.

## Beheer en herstel

Gebruik `just deploy-woodpecker` voor latere NixOS-updates. Behoud de datadisk;
het image is voor de eerste provisioning. Neem beide disks mee in de
Proxmox-back-up voordat je echte workflows activeert. Stop de agent en server
voor een losse kopie van SQLite en de servicegegevens. Behandel state en
back-ups als geheim; bewaar ook de interne backend-CA zodat de proxy na herstel
hetzelfde certificaat kan blijven vertrouwen.
