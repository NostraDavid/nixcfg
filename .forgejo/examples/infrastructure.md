# Begrens het geheugengebruik van de voorbeeldweergave

## Context

De dienst `preview.service` maakt miniaturen van geüploade afbeeldingen. In de
testomgeving deelt hij een virtuele machine met de wachtrijbeheerder. Eén grote
afbeelding kan al het beschikbare geheugen opeisen.

## Doel

Leg in het declaratieve testprofiel voor systemd een harde geheugenlimiet van
512 MiB vast voor `preview.service`. Nu geldt er geen limiet.

## Afbakening

Gebruik uitsluitend een geïsoleerde lokale testmachine met 2 GiB geheugen en
synthetische afbeeldingen. Een uitrol naar gedeelde omgevingen valt buiten dit
ticket.

## Acceptatiecriteria

- [ ] De actieve waarde van `MemoryMax` voor `preview.service` bedraagt ook na
      een herstart 536870912 bytes.
- [ ] De geheugenlimiet van `queue.service` blijft onbeperkt.

## Testen en verificatie

- [ ] Bouw de testmachine met het nieuwe profiel en herstart haar.
      `systemctl show -p MemoryMax preview.service queue.service` geeft
      achtereenvolgens `536870912` en `infinity`.
- [ ] Laat de dienst een effen PNG van 800 bij 600 pixels verwerken. De
      uitvoermap bevat een leesbare miniatuur van 160 bij 120 pixels.
- [ ] Herstel het vorige profiel op de testmachine.
      `systemctl show -p MemoryMax preview.service` geeft weer
      `MemoryMax=infinity`.

## Risico's en impact

Bij overschrijding kan systemd de verwerking afbreken. Herstel dan het vorige
profiel en bied de afbeelding opnieuw aan.
