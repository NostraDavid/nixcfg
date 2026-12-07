# CTB: TimescaleDB-leeslaag

De PostgreSQL 17-instantie op `ctb-data` is alleen voor de versieerbare
CTB-leeslaag. Dagster blijft de enige invoerproducent. De projectie leest
dezelfde gevalideerde Curated Parquet, manifests en ODCS als het Dashboard.
Keycloak, Dagster-metadata en de NFS-publicatie worden niet gemigreerd.

## Eerst in de achtergrond

Met `servingTcpEnabled` en `dashboardSqlEnabled` op `false` werkt PostgreSQL
alleen via de lokale socket. De `ctb-projection.timer` volgt de NFS-publicatie
voor BTC-EUR en ADA-EUR; hij kan geen gegevens ophalen bij Bitvavo. PostgreSQL
staat op de aparte CTB-datadisk. De systeemeenheid initialiseert de database
alleen op de gecontroleerde mount en maakt geen nieuwe disk aan.

Controleer op VM 117:

```sh
systemctl status postgresql ctb-serving-schema ctb-projection.timer
journalctl -u ctb-projection -n 40 --no-pager
sudo -u postgres psql -d ctb_serving -c 'TABLE ctb_serving.coverage'
sudo -u postgres psql -d ctb_serving -c \
  'SELECT extversion FROM pg_extension WHERE extname = $$timescaledb$$'
df -h /srv/ctb-data
```

`covered_from` is inclusief, `covered_through` exclusief. Vergelijk met
`minute_through` en `daily_through` in
`/srv/ctb-data/snapshots/ctb-dashboard-live/publication.json`. Controleer ook
dat Dagster en de NFS-timer blijven draaien. Normale timer-runs projecteren per
markt maximaal 720 minuten en 14 dagen per keer, met overlap voor wijzigingen in
de nieuwste publicaties. Oudere correcties binnen een geprojecteerde reeks
vereisen replay; een oudere datum buiten de reeks blijft via NFS leesbaar.

## Omschakeling en terugval

1. Importeer Parquet in een wegwerpdatabase en vergelijk dagelijkse en
   minuutpagina's: exacte decimalen, paginering, ontbrekende posities, expliciet
   lege posities, afgewezen versies en verouderde fallback. Vergelijk het
   schrijf- en leesgedrag met PostgreSQL zonder hypertable. Meet de verwachte
   databankgrootte naast de Parquet- en WAL-ruimte; de huidige disk is niet
   gedimensioneerd voor honderden markten over jaren.
   `hosts/virtual/ctb-data/test-serving.sh --pg-bin /pad/naar/bin` vergelijkt
   dezelfde synthetische rijen en indexen en test een logisch herstel. Draai de
   test op een systeem met voldoende vrije schijfruimte, niet op VM 117. De
   eerste meting gebruikte ongeveer 240 MB voor 1,02 miljoen posities. Lineair
   doorgetrokken is dat circa 124 GB voor vijf jaar minuten bij 200 volledig
   gedekte markten, nog zonder WAL, Parquet of backups.
2. Test `pg_dump -Fc` en herstel op een andere instantie met dezelfde
   PostgreSQL- en TimescaleDB-versies. Maak de rollen opnieuw aan, activeer de
   extensie, voer `timescaledb_pre_restore()` uit, herstel met `pg_restore`
   zonder parallelle jobs, en voer `timescaledb_post_restore()` uit. Vergelijk
   coverage, candles, provenance en rechten. Test ook replay vanaf Parquet.
3. Configureer privé mTLS vóór je `servingTcpEnabled` aanzet. Daarna mag alleen
   een toegestane K3s-node PostgreSQL bereiken. Het clientcertificaat hoort bij
   `ctb_reader`; de servernaam of het IP in de conninfo moet in het
   servercertificaat staan. De serverbestanden
   `/etc/ctb/serving-tls/{server.crt,server.key,client-ca.crt}` worden buiten
   Git aan de VM geleverd (`root:postgres`, map `0750`, bestanden `0640`).
   Gebruik `sslmode=verify-full` aan de clientkant.
4. Test vanuit een tijdelijk Pod met de read-only clientrol. Dezelfde verbinding
   mag geen DDL, schrijftoegang of toegang tot een andere database bieden. Lever
   het geteste Dashboard-image en de Kubernetes Secret voor de conninfo en de
   client-TLS-materialen. Secret `ctb/ctb-dashboard-serving` bevat `conninfo`,
   `client.crt`, `client.key` en `server-ca.crt`. De bestanden komen beschikbaar
   onder `/etc/ctb/serving`. Bijvoorbeeld, met een IP-SAN voor de VM in het
   servercertificaat:

   ```text
   host=192.168.2.117 port=5432 dbname=ctb_serving user=ctb_reader sslmode=verify-full sslrootcert=/etc/ctb/serving/server-ca.crt sslcert=/etc/ctb/serving/client.crt sslkey=/etc/ctb/serving/client.key
   ```

   Zet pas daarna `dashboardSqlEnabled` aan en vergelijk geauthenticeerde
   requests met NFS op dezelfde publicatiegrens. Controleer anonieme afwijzing,
   de live opvolging en de NFS-fallback.

Om het Dashboard terug te zetten, zet je `dashboardSqlEnabled` weer op `false`
en activeer je de K3s-configuratie. De NFS-mounts en de vorige snapshotclaim
blijven beschikbaar. `servingTcpEnabled` kan apart uit. Pauzeer de
projectietimer vóór een herstel of handmatige replay. Verwijder geen Parquet of
manifests om ruimte te maken voor deze database.
