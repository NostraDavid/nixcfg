# Dagster via Homepage

De groep **CTB** op <https://home.powerlan.empire/> linkt naar het
CTB-dashboard. Met `dagsterDashboardEnabled` komt daar een koppeling naar
<https://ctb.apps.powerlan.empire/dagster/> bij. Gebruik dezelfde CTB-aanmelding
met FreeIPA. Als je nog niet bent aangemeld, brengt CTB je na de aanmelding
terug naar de aangevraagde Dagster-pagina.

Met `dagsterOperatorEnabled` kan de aangewezen operator publieke Bitvavo-jobs
configureren en starten in **Launchpad** en de negen goedgekeurde publieke
schema's aan- en uitzetten onder **Automation → Schedules**. Zonder die
instelling is de interface alleen-lezen. De proxy eist voor bediening de
afzonderlijke Dagster-toestemming van het FreeIPA-account `nostradavid`. Het
CTB-dashboard gebruikt die toestemming niet. Bij een nieuwe
Keycloak-LDAP-provider moet de ingestelde `dagsterOperatorSubject` opnieuw
worden gecontroleerd.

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
| Orderboek en MiCA-orderboek       | `bitvavo_raw_order_book_job`, `bitvavo_order_book_snapshot_job`, `bitvavo_order_book_report_job`     |
| Publieke trades en MiCA-trades    | `bitvavo_trades_job`, `bitvavo_trade_report_job`                                                     |

Gebruik de bijbehorende jobs zonder `raw_` daarna om die drie opgeslagen
antwoorden te verwerken. Voor candles, tickers en MiCA-rapporten kun je ook de
`bitvavo_raw_*`-job kiezen om gegevens op te slaan zonder afgeleide verwerking.
Voor tickers en MiCA-rapporten zijn ook de losse `canonical`, `normalized` en
`curated` verwerkingsjobs beschikbaar. Voer die in volgorde uit om opgeslagen
Raw te verwerken zonder een nieuwe aanvraag. `bitvavo_public_trade_rebuild_job`
leest een bestaand capture-checkpoint en doet ook geen Bitvavo-aanvragen. Stel
in `bitvavo_public_trade_capture_job` onder
`ops.advance_public_trade_capture.config` naast de markt en UTC-grenzen ook
`max_downloads: 1` en `max_nodes: 1` in. Een geslaagde run verwerkt hoogstens
één venster en bewijst geen volledige dekking. Tickers en orderboeken leveren
momentopnamen; de API kan oudere momentopnamen niet alsnog ophalen. Bouw
historische dekking in begrensde partities op; een vol resultaat bewijst niet
dat alle trades zijn opgehaald. Handmatige publieke runs mogen de 434 markten
uit `operator-priority.json` gebruiken; een wildcard voor alle markten is alleen
toegelaten voor de drie ticker-endpoints. De automatische minuutingestie blijft
beperkt tot BTC-EUR en ADA-EUR. Deze bediening geeft geen toegang tot
privéaccounts, trading of uitbetalingen. Annuleren, runs verwijderen, sensoren
wijzigen en schema's resetten of proefdraaien blijven uit. Nieuwe jobdefinities,
aangepaste cronregels en bredere marktgroepen gaan via een CTB-release; ze zijn
geen vrije invoer in de browser.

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

## Automatische backfill van directe Bitvavo-dagcandles

`nativeDailyBackfillEnabled` schakelt de backfill op VM 117 in.
`hosts/virtual/ctb-data/native-daily/cohort.json` legt één UTC-venster en een
geordende lijst toegelaten markten vast. Controleer die lijst tegen een recente,
geverifieerde marktcatalogus. Wijzig de lijst niet op basis van een
browserfilter.

De bestaande candlesensor laat ander werk voorgaan en dient maximaal één nieuwe
markt per evaluatie in. De publicatie van BTC-EUR en ADA-EUR mag dan hoogstens
225 seconden achterlopen; het bekende anonieme Bitvavo-budget moet minstens 32
punten over hebben. De job controleert de voorwaarden opnieuw voordat hij
Bitvavo mag aanroepen. Bij een onverwachte fout stopt de backfill voor controle.
De minuutverwerking en de enkele wachtrij blijven actief.

Volg `bitvavo_native_daily_candles_job` en `native_daily_backfill` in de
sensorcursor. De sensor en NFS-uitgever lezen dezelfde vastgelegde lijst. De
uitgever slaat markten zonder Curated-artefact over en verifieert het artefact
en het behouden contract voordat het zichtbaar wordt. Een lege bronwaarneming
telt als afgehandeld, niet als ongepubliceerde dag.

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

## Terugkerende publieke captures

De producerrelease registreert negen dag- en uurschema's in UTC. De markten- en
assetscatalogus en de drie marktbrede ticker-captures vormen de eerste groep. De
BTC-EUR-captures voor orderboeken en trades, inclusief MiCA, vormen twee aparte
pilotgroepen. Zet deze schema's per stuk aan of uit via **Automation →
Schedules** of de Dagster-CLI van de producerbeheerder. Controleer per groep de
eerste tick, Raw-receipt en candleversheid voordat je uitbreidt. Gebruik het
CTB-runbook `docs/runbooks/bitvavo-recurring-public-captures.md` voor de namen
en cadans.

De vijf catalogus- en tickerschema's verwerken hun eigen Raw-capture tot Curated
in dezelfde run. Alleen Raw vraagt Bitvavo anoniem om één snapshot. De
verwerkingsstappen gebruiken de exacte capture- en artefact-ID's uit die run.
Een mislukte verwerking geldt niet als een nieuwe publicatie: het dashboard
houdt de vorige gevalideerde data. De vier pilots verzamelen vooralsnog alleen
Raw of een checkpoint.

De schema's slaan een drukke wachtrij, onvoldoende API-budget en oude slots
over, in plaats van gemiste captures in te halen. De bestaande candle-sensor
blijft verantwoordelijk voor BTC-EUR en ADA-EUR; `/time` blijft een handmatige
diagnose. Stop bij een releasewissel eerst ook de actieve schema's zodat je de
wachtrij veilig kunt laten leeglopen. Zet na de wissel alleen de eerder actieve
schema's terug aan.

Activeer de pilots pas nadat een nieuwe geplande run zijn eigen Curated-receipt
heeft gepubliceerd en de BTC/ADA-candles vers zijn gebleven. Zet eerst het
gewone orderboek aan, daarna het MiCA-orderboek, daarna de gewone en
MiCA-trades. Controleer na iedere eerste tick het exacte venster, de opgeslagen
Raw-capture en de Curated-readback. De gewone tradepilot schrijft een
minuutcheckpoint; dat staat los van het UTC-dagcheckpoint dat het dashboard
leest.

De jobs dekken de elf publieke Bitvavo Exchange REST-operaties. Dat betekent
niet dat alle markten, intervallen of orderboekdieptes automatisch worden
opgeslagen. De API levert geen oude orderboek- of tickersnapshots.

De publieke [WebSocket-abonnementen] zijn `ticker`, `ticker24h`, `book`,
`trades` en `candles`. Ze zijn niet aangesloten; voeg ze apart toe voor live
updates en reconcileer waar mogelijk met de REST-captures. Privéreads, zoals
saldi en accountgeschiedenis, vereisen een afzonderlijk goedgekeurde koppeling.
Volgens de [Bitvavo-rechten] vereisen de reads van eigen orders en trades ook
handelsrechten. Gebruik die rechten niet als algemene oplossing voor ingestie.
Orders plaatsen of annuleren en opnames zijn geen ingestie.

[WebSocket-abonnementen]: https://docs.bitvavo.com/docs/websocket-api/
[Bitvavo-rechten]: https://docs.bitvavo.com/docs/rest-api/introduction/#permissions
