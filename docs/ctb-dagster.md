# Dagster via Homepage

De groep **CTB** op <https://home.powerlan.empire/> linkt naar het
candledashboard. Met `dagsterDashboardEnabled` komt daar een koppeling naar
<https://ctb.apps.powerlan.empire/dagster/> bij. Gebruik dezelfde CTB-aanmelding
met FreeIPA. Als je nog niet bent aangemeld, open de Dagster-link na de
aanmelding opnieuw.

Met `dagsterOperatorEnabled` kan de aangewezen operator publieke Bitvavo-jobs
configureren en starten in **Launchpad**. Zonder die instelling is de interface
alleen-lezen. De proxy eist voor bediening de afzonderlijke Dagster-toestemming
van het FreeIPA-account `nostradavid`. Het candledashboard gebruikt die
toestemming niet. Bij een nieuwe Keycloak-LDAP-provider moet de ingestelde
`dagsterOperatorSubject` opnieuw worden gecontroleerd.

Dagster zet een aanvraag in de bestaande wachtrij. De daemon op VM 117 voert
maximaal één run tegelijk uit en blijft de enige invoerproducent. De webserver
kan geen Bitvavo-aanvragen doen en staat niet rechtstreeks op het LAN. De proxy
controleert ook GraphQL en WebSocket-verbindingen en stuurt geen
CTB-sessiecookies door. Met operatorbediening aan mogen alleen de lokale proxy
en root de webserver rechtstreeks bereiken.

## Jobs starten

Open de gewenste job in **Jobs → Launchpad**. Controleer markt, tijdvenster en
limieten vóór je **Launch Run** kiest. Een jobdefinitie of terugkerende
productieschedule voeg je toe aan de CTB-code; Launchpad configureert een
uitvoering van een bestaande job.

| Dataset                           | Job                                                                                                  |
| --------------------------------- | ---------------------------------------------------------------------------------------------------- |
| Markten, assets, servertijd       | `bitvavo_raw_market_catalogue_job`, `bitvavo_raw_asset_catalogue_job`, `bitvavo_raw_server_time_job` |
| Minuut- en dagcandles             | `bitvavo_intraday_candles_job`, `bitvavo_candles_job`                                                |
| Tickers: prijs, bied/laat, 24 uur | `bitvavo_ticker_prices_job`, `bitvavo_ticker_book_job`, `bitvavo_ticker_24h_job`                     |
| Orderboek en MiCA-orderboek       | `bitvavo_order_book_snapshot_job`, `bitvavo_order_book_report_job`                                   |
| Publieke trades en MiCA-trades    | `bitvavo_trades_job`, `bitvavo_trade_report_job`                                                     |

Gebruik de bijbehorende jobs zonder `raw_` daarna om die drie opgeslagen
antwoorden te verwerken. Voor candles, tickers en MiCA-rapporten kun je ook de
`bitvavo_raw_*`-job kiezen om gegevens op te slaan zonder afgeleide verwerking.
Tickers en orderboeken leveren momentopnamen; de API kan oudere momentopnamen
niet alsnog ophalen. Bouw historische dekking in begrensde partities op; een vol
resultaat bewijst niet dat alle trades zijn opgehaald. Handmatige publieke runs
mogen de 434 markten uit `operator-priority.json` gebruiken; een wildcard voor
alle markten is alleen toegelaten voor de drie ticker-endpoints. De bestaande
automatische candle-ingestie blijft beperkt tot BTC-EUR en ADA-EUR. Deze
bediening geeft geen toegang tot privéaccounts, trading of uitbetalingen.
Annuleren, runs verwijderen en sensorproeven blijven uit.

De toelating staat los van de UI. Op VM 117 publiceert
`producer.sh apply-operator-priority` als `ctb-producer` de vastgelegde
toelating onder het bestaande Raw-slot. Deze opdracht doet geen API-aanvragen en
start geen runs. Gebruik `producer.sh restore-bootstrap-priority` vóór je de
bredere toelating verwijdert, een nieuwe marktensnapshot invoert, of een oude
NixOS-generatie zonder de ruimere toelating activeert.

## Uitrol en controle

De webrelease voegt alleen de gehashte wheels uit
`hosts/virtual/ctb-data/dagster-view/requirements.txt` toe aan de bestaande
CTB-release. Installeer ze zonder afhankelijkheden en zonder netwerk op VM 117;
pak de vooraf gebouwde en gecontroleerde `site-packages` uit onder
`/opt/ctb/dagster-view/<webpaketrevisie>/` als root. Zet daarna pas het bestand
`/etc/ctb/dagster-view/ready`. De producent-venv zelf blijft ongewijzigd.
`dagsterWebPackagesRevision` kiest de webwheels; `producerRevision` kiest de
producentrelease in `infra/network/ctb.json`. De twee revisies hoeven niet
gelijk te zijn als de Python-ABI en de Dagster- en runtime-lock ongewijzigd
blijven. Dagster 1.13.31 verklaart geen officiële ondersteuning voor Python
3.15. Test de webrelease daarom opnieuw bij een upgrade van Dagster of Python.

1. Installeer op VM 117 de bij de producent passende Dagster-webrelease en
   activeer alleen de data-VM-configuratie. Controleer lokaal
   `/dagster/server_info`, de geladen `ctb-producer`-locatie, runhistorie en
   uitgeschakelde schrijfacties. Controleer dat de Daemon- en NFS-units nog
   draaien.
2. Lever alleen het publieke CA-certificaat van de private Caddy-backend aan de
   centrale proxy als `/srv/proxy/ctb-dagster-backend-root.crt`. Controleer een
   vertrouwde TLS-verbinding vanaf de proxy en bevestig dat andere hosts de
   backend niet kunnen bereiken.
3. Voor operatorbediening: installeer eerst het Dashboard-image met
   `/internal/dagster-access` en de bedoelde subject-ID. Activeer dan de
   strengere proxycontrole terwijl de webserver nog alleen-lezen draait.
   Controleer anonieme afwijzing en afwijzing voor een CTB-sessie zonder
   Dagster-rechten. Controleer dat GraphQL-POSTs alleen van dezelfde oorsprong
   worden toegelaten.
4. Activeer daarna de operatorwebserver en Homepage. Controleer dat een
   toegestane run via de wachtrij bij de bestaande daemon terechtkomt. Bij
   rollback zet je eerst de webserver terug naar alleen-lezen voordat je de
   strengere proxycontrole terugdraait.

## Producentrelease bijwerken

Bouw de vastgelegde `dagster-runtime/uv.lock` met `uv sync --locked --no-dev` op
het definitieve releasepad op VM 117. Controleer het bronarchief, de
servicegebruiker, de geselecteerde Python-versie en de geladen definities. Stop
de viewer en de candlesensor en laat de wachtrij leeglopen. Stop de producent en
pauzeer de publicatie- en projectietimers. NFS en PostgreSQL blijven draaien.

Vervang het bestaande `var/bootstrap-v1.ok` atomair onder `.producer.lock` door
de nieuwe revisie. Voer de bootstrap **niet** opnieuw uit. Zet de candlesensor
terug op `RUNNING` voordat je de nieuwe NixOS-generatie activeert. Bij terugval
horen de vorige generatie en de vorige marker bij elkaar. Behoud Dagster-opslag,
Raw-captures en afgeleide publicaties.

## Tickerreplay zonder netwerk

Controleer de identiteit en checksum van de nieuwste geldige Raw-capture voor de
gewenste scope. Start in deze volgorde en wacht steeds op `SUCCESS`:
`bitvavo_canonical_ticker_prices_job`, `bitvavo_normalized_ticker_prices_job` en
`bitvavo_curated_ticker_prices_job`. Gebruik voor alle markten in alle drie
`resources.ticker_price_store.config.market: null`. Start geen Raw- of
gecombineerde tickerjob voor een replay.

Controleer dat elke publicatiereceipt naar dezelfde Raw-capture verwijst en dat
de afgeleide artefacten op elkaar aansluiten. Een weggelaten prijs wordt bij
alle markten als ontbrekend bewaard in Canonical; Normalized en Curated bevatten
alleen de aanwezige exacte prijzen, met `source_null_price` als waarschuwing.
