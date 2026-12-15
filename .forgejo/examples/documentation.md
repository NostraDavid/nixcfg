# Beschrijf hoe redacteuren een artikel lokaal bekijken

## Context

Nieuwe redacteuren krijgen een lokale kopie van de handleiding met MkDocs al
geïnstalleerd. De README beschrijft alleen publicatie. Redacteuren willen vóór
indiening zien hoe koppen en lijsten eruitzien in de browser.

## Doel

Voeg in `README.md` vóór **Publiceren** de sectie **Lokaal bekijken** toe voor
redacteuren zonder ervaring met een lokale webserver.

## Acceptatiecriteria

- [ ] De sectie benoemt de projectmap met `mkdocs.yml` als startpunt en geeft
      het startcommando, het lokale adres en de toetscombinatie om te stoppen.
- [ ] Een voorbeeld laat zien hoe een opgeslagen wijziging in `docs/index.md`
      zichtbaar wordt en hoe de redacteur die wijziging ongedaan maakt.

## Testen en verificatie

- [ ] Volg de sectie in een schone lokale projectkopie. Start `mkdocs serve`
      vanuit de beschreven map en open `http://127.0.0.1:8000/`. De browser
      toont de startpagina.
- [ ] Voeg onder de eerste kop de tekst `Proefversie 42` toe en sla op. De tekst
      verschijnt in de browser. Verwijder de regel en sla opnieuw op: de tekst
      verdwijnt.
- [ ] Druk in de terminal op `Ctrl+C`. De opdrachtprompt keert terug en een
      nieuw verzoek naar het lokale adres krijgt geen verbinding.
