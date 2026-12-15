# Controleer dat twee lezers niet tegelijk hetzelfde boek kunnen lenen

## Context

Het uitleenmodel kent één exemplaar en twee lezers, A en B. Elke lezer heeft een
eigen vlag `geleend`, aanvankelijk onwaar. Een lezer mag het boek nemen als
beide vlaggen onwaar zijn en mag alleen de eigen lening beëindigen. Elke
handeling is één ondeelbare toestandsovergang.

## Doel

Lever een uitvoerbare, uitputtende controle van dit eindige model op. De
uitspraak geldt niet voor de daadwerkelijke database of voor meer exemplaren.

## Invarianten

Er is geen bereikbare toestand waarin beide vlaggen waar zijn.

## Acceptatiecriteria

- [ ] Het verslag geeft de bereikbare toestanden en de uitkomst voor de
      invariant, met een pad vanaf de begintoestand bij een overtreding.
- [ ] De controle onderscheidt het beschreven model van een foutieve variant
      waarin een lezer bij het lenen alleen de eigen vlag controleert.

## Testen en verificatie

- [ ] Verken alle geldige handelingen vanuit iedere nieuw gevonden toestand
      totdat er geen toestanden bijkomen. Het oorspronkelijke model heeft drie
      bereikbare toestanden en geen overtreding.
- [ ] Herhaal dit voor de foutieve variant. De vierde toestand is bereikbaar na
      twee leenhandelingen, eerst door A en dan door B of andersom.

## Bewijs van voltooiing

Lever het model, het uitvoercommando, de gebruikte gereedschapsversie en beide
controleverslagen op.
