# Kies een opslagvorm voor de voortgang van de bestandsimport

## Context

Een proces leest een onveranderlijk CSV-bestand en schrijft per duizend regels
één transactie naar PostgreSQL. Na een storing begint de import opnieuw. De
importeur kan op een andere machine worden hervat.

## Doel

Lever de technisch verantwoordelijke een voorstel voor een architectuurbesluit
in `docs/adr/importvoortgang.md`. Het voorstel krijgt de status **Concept**.
Goedkeuring en implementatie vallen buiten dit ticket.

## Randvoorwaarden

Beide machines hebben vooraf een lokale kopie van het bestand met dezelfde
SHA-256 en toegang tot de bestaande database. Er is geen gedeeld
bestandssysteem. Er mag geen nieuwe beheerde dienst bij komen. Elke eerder
vastgelegde gegevensregel die de importeur opnieuw inleest, telt als herlezen,
ook als hij de regel daarna overslaat.

## Acceptatiecriteria

- [ ] Het voorstel vergelijkt opnieuw beginnen, een lokaal voortgangsbestand en
      een voortgangstabel op gegevensverlies, dubbel werk en beheerlast.
- [ ] Het voorstel motiveert per alternatief of hervatten op een andere machine
      mogelijk is en onderbouwt één aanbeveling.
- [ ] De aanbeveling slaat geen ongeschreven regels over en hoeft na een storing
      hoogstens één batch opnieuw te lezen.

## Testen en verificatie

- [ ] Volg voor elk alternatief op papier de verwerking van 2500 regels met een
      storing vlak vóór en vlak na de tweede commit. Bepaal de eerste regel die
      de andere machine opnieuw leest. Vóór de commit zijn de eerste 1000 regels
      vastgelegd en erna de eerste 2000. In beide gevallen eindigt de aanbevolen
      aanpak met alle 2500 regels en hoogstens 1000 herlezen regels.
