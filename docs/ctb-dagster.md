# Dagster via Homepage

De groep **CTB** op <https://home.powerlan.empire/> linkt naar het
candledashboard. Met `dagsterDashboardEnabled` komt daar een koppeling naar
<https://ctb.apps.powerlan.empire/dagster/> bij. Gebruik dezelfde CTB-aanmelding
met FreeIPA. Als je nog niet bent aangemeld, open de Dagster-link na de
aanmelding opnieuw.

De Dagster-interface is alleen-lezen: je kunt runs bekijken, maar geen runs
starten en geen schedules of sensors wijzigen. De bestaande daemon op VM 117
blijft de enige ingestieproducent. De webserver heeft geen directe LAN-poort;
alleen de centrale proxy kan de private HTTPS-backend bereiken.

De proxy controleert iedere Dagster-aanvraag tegen de bestaande CTB-sessie.
Daarvoor geldt de huidige toelating tot CTB: alleen het bestaande
FreeIPA-account `nostradavid`. Verruim die toelating niet zonder eerst een
afzonderlijke Dagster-autorisatieregel in te voeren of deze publicatie uit te
schakelen. CTB-sessiecookies gaan niet naar Dagster. Houd Keycloak-beheer,
Prometheus en Jaeger buiten deze route.

## Uitrol en controle

De webrelease voegt alleen de gehashte wheels uit
`hosts/virtual/ctb-data/dagster-view/requirements.txt` toe aan de bestaande
CTB-release. Installeer ze zonder afhankelijkheden en zonder netwerk op VM 117;
pak de vooraf gebouwde en gecontroleerde `site-packages` uit onder
`/opt/ctb/dagster-view/<producentrevisie>/` als root. Zet daarna pas het bestand
`/etc/ctb/dagster-view/ready`. De producent-venv zelf blijft ongewijzigd.
Dagster 1.13.31 verklaart geen officiële ondersteuning voor Python 3.15. Test de
webrelease daarom opnieuw bij een upgrade van Dagster of Python.

1. Installeer op VM 117 de bij de producent passende Dagster-webrelease en
   activeer alleen de data-VM-configuratie. Controleer lokaal
   `/dagster/server_info`, de geladen `ctb-producer`-locatie, runhistorie en
   uitgeschakelde schrijfacties. Controleer dat de Daemon- en NFS-units nog
   draaien.
2. Lever alleen het publieke CA-certificaat van de private Caddy-backend aan de
   centrale proxy als `/srv/proxy/ctb-dagster-backend-root.crt`. Controleer een
   vertrouwde TLS-verbinding vanaf de proxy en bevestig dat andere hosts de
   backend niet kunnen bereiken.
3. Activeer de proxy. Controleer anonimiteit op HTML én GraphQL: anonieme
   clients mogen geen Dagster-inhoud lezen, ook niet via een directe
   GraphQL-aanvraag. Test vervolgens via een normale CTB-sessie.
4. Activeer de Homepage-koppeling pas na de proxycontrole. Bij rollback zet je
   de koppeling en de route uit voordat je de webserver uitzet.
