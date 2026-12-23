# Wydania paczki ArkSylab dla Mudleta

Notatki poniżej są pobierane automatycznie przez workflow wydania do opisu GitHub Release.

## v1.0.0

Pierwsze wydanie portu ArkSylab dla klienta Mudlet:
- szyfrowanie i odczyt wypowiedzi `as` / `ash` wszystkimi nośnikami mowy profilu Arkadii zgodnie z rdzeniem `arksylab-js` `v1.2.0`;
- wybór odbiorcy z jawnego tokenu `ob_<numer>`, puli opisów i odmian (GMCP `Objects.Nums`/`Objects.Data` pasywnie, bez pytań w tle) oraz pasywna pamięć odmiany z `odmien` (linie `odmien` zawsze widoczne);
- automatyczny dialekt z rasy (`char.info`) i ręczny wybór `/arksylab dialekt`;
- zarządzanie szerokością ekranu `/arksylab szerokosc` przez GMCP `char.options` z zachowaniem oryginału;
- trwałe ustawienia i klucz pochodny per postać w katalogu profilu Mudlet, z zabezpieczeniem przed nadpisaniem danych przed poznaniem `id` postaci;
- okno kolorów Geyser (24 próbki, dwie linie podglądu, tryb otwarty/hasło, bez suwaka alfa) i komendy hex;
- aktualizator ze statycznego `latest.json` z GitHub Releases (powiadomienie na starcie, instalacja tylko na komendę `/arksylab aktualizuj`).
- rejestracja triggera i aliasów jako elementów tymczasowych Mudleta — bez zapisu w XML profilu i bez duplikatów po odinstalowaniu lub restarcie profilu (zweryfikowane testami natywnymi na oficjalnym Mudlecie 5.0.1).
