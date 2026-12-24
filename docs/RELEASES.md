# Wydania paczki ArkSylab dla Mudleta

Notatki poniżej są pobierane automatycznie przez workflow wydania do opisu GitHub Release.

## v1.0.6

Przebudowa parsera mowy na wspólny rdzeń `arksylab-js` **1.3.0** (bez zmian szyfrowania i komunikacji `GMCP` oraz bez aktywnego odpytywania komendą `odmien`):
- parser przysłówków i adresatów korzysta z tej samej logiki co wtyczki pozostałych klientów, opartej na zweryfikowanym w grze modelu i słowniku 1274 przysłówków: rozpoznaje skróty (minimum 3 litery dla pierwszego słowa, także skrót drugiego słowa frazy), frazy wielowyrazowe (np. `przez lzy`), kropkę wyłączającą domyślny przysłówek oraz przysłówek przed `do` (`ppowiedz skr do ...`);
- `ppowiedz` i `"` traktują `do` jako adresata tylko na pierwszej pozycji albo bezpośrednio po rozpoznanym przysłówku; sam przysłówek bez treści w `ppowiedz` i `"` trafia do zwykłej treści zgodnie z grą, a w `pkrzyknij` bez treści jest lokalnie odmawiany — wtyczka koduje wyłącznie niepustą treść;
- wielosłowowe adresaty są rozpoznawane także przy pustym cache odmiany na podstawie pasywnych opisów `GMCP` (`desc`): uporządkowany podciąg przymiotników zakończony rzeczownikiem, z poluzowanym tematem dla krótkich przymiotników (`duzy` -> `duzego`), przy zachowanej odmowie gdy po adresacie nie ma treści i zachowanym fallbackiem pierwszego słowa dla nazw z `Rozpoznawane nazwy`;
- pasywne nasłuchiwanie ręcznego `odmien` pozostaje bez zmian: cache wyłącznie w pamięci RAM (LRU 100 wpisów na sesję postaci), linie `odmien` nigdy nie są ukrywane, a wtyczka sama nie wysyła komend `odmien`.

## v1.0.5

Naprawa obsługi błędu pobierania w aktualizatorze wykrytego w przeglądzie kodu przed publikacją w katalogu paczek (bez zmian szyfrowania i komunikacji `GMCP`):
- aktualizator: handler zdarzenia `sysDownloadError` odczytuje teraz ścieżkę pliku z właściwego argumentu — Mudlet przekazuje do tego zdarzenia `(nazwaZdarzenia, komunikatBłędu, ścieżkaPliku, url, odpowiedź)`, a poprzednia wersja oczekiwała ścieżki na pozycji komunikatu błędu, przez co nieudane pobieranie z sieci nie wyświetlało komunikatu o błędzie i zostawiało aktywne handlery;
- testy jednostkowe `sysDownloadError` wywołują handlery zgodnie z rzeczywistą kolejnością argumentów Mudleta, a nowy test natywny na prawdziwym Mudlecie **5.1.2** sprawdza pełną ścieżkę pobierania HTTP 404 wyłącznie z lokalnego serwera na `127.0.0.1` (bez połączeń zewnętrznych): błąd obcego pliku jest ignorowany, błąd naszego pliku daje dokładnie jeden komunikat o nieudanej aktualizacji i sprząta handlery;
- aktualizator pozwala na przekazanie alternatywnego adresu metadanych przez zależność `metaUrl` (wykorzystywane wyłącznie w testach).

## v1.0.4

Wzmocnienie odporności aktualizatora i zapisu ustawień (bez zmian logiki szyfrowania i komunikacji `GMCP`):
- aktualizator: komunikat o udanej aktualizacji wypisywany jest wyłącznie po potwierdzonej instalacji nowej paczki — gdy instalacja zwróci błąd lub zgłosi wyjątek, pobrany plik paczki zostaje zachowany na dysku, a gracz dostaje jednoznaczny komunikat o nieudanej instalacji zamiast fałszywego sukcesu;
- aktualizator: błędy pobierania dotyczące innych plików (z innych źródeł w tym samym profilu Mudleta) nie przerywają już trwającej aktualizacji — reagujemy tylko na błąd pobrania naszych plików metadanych i paczki;
- ustawienia: nieudany zapis na dysk (`echo`, kolory, wybór dialektu) przywraca poprzedni stan w pamięci i pokazuje komunikat o błędzie zapisu zamiast komunikatu o sukcesie lub fałszywego stanu;
- opis paczki (`description` w `config.lua`) pozostaje dwujęzyczny i zapisany w UTF-8, bez numeru wersji w README;
- testy natywne i sondy paczki w CI przypięte do oficjalnych paczek najnowszego Mudleta **5.1.2** (z kontrolą sum SHA-256) zgodnie z Qt **6.11.3** dla platformy offscreen na macOS.

## v1.0.3

Zmiana wyłącznie metadanych paczki — pola `description` w `config.lua`:
- nowy dwujęzyczny opis: `ArkSylab - sylabowy kamuflaż mowy do gry Arkadia MUD (arkadia.rpg.pl) dla klienta Mudlet. ArkSylab - syllabic speech steganography for Arkadia MUD (arkadia.rpg.pl), Mudlet client.`;
- kod wtyczki oraz obsługa `GMCP` i dialektu automatycznego pozostają identyczne jak w wydaniu 1.0.2;
- plik `config.lua` jest zapisywany w kodowaniu UTF-8, bez pola `created`, a paczka `.mpackage` ma nadal dokładnie 9 wpisów (pliki podstawowe oraz biblioteki natywne dla systemów Linux, Windows i macOS zgodne z manifestami).

## v1.0.2

Spójne komunikaty dialektu automatycznego z wtyczkami pozostałych klientów (biblioteka rdzenia `arksylab-js` pozostaje przypięta do `v1.2.0` bez zmian):
- usunięty komunikat o trwającym ustalaniu rasy — po `/arksylab dialekt auto` przy nieznanej rasie w pamięci GMCP wtyczka cicho czeka na odpowiedź (do 3 s) i pokazuje wynik albo fallback;
- komunikat `Ustawiono dialekt: <nazwa>.` wypisywany jest przy ręcznym wyborze dialektu, przy `dialekt auto` ze znaną rasą, po otrzymaniu znanej rasy w oknie 3 s (również dla `czlowiek`) oraz przy starcie w trybie auto;
- nieudane auto-dobranie dialektu (upłynięcie 3 s bez odpowiedzi albo nieznana rasa w odpowiedzi) wypisuje `Auto dialekt niedostepne; fallback: czlowiek.` i ustawia dialekt `czlowiek` — komunikat pojawia się przy każdej kolejnej nieudanej próbie ręcznej, bez ucinania;
- późna znana rasa po zakończeniu próby zmienia dialekt i pokazuje komunikat tylko wtedy, gdy zmienia się faktyczny dialekt; pakiety GMCP `char.info` w trybie ręcznym nigdy nie nadpisują wyboru gracza i nic nie wypisują;
- przy starcie z zapisanym trybem ręcznym wtyczka wypisuje jeden komunikat z aktualnym dialektem, a przy przeładowaniu paczki w trakcie sesji z już dostępną rasą w GMCP komunikat startowy pojawia się dokładnie raz (bez podwójnego uruchamiania sesji tymczasowej);
- gałąź komendy `dialekt auto` w module komend tylko deleguje do kontrolera dialektu, dzięki czemu komunikaty auto nie są nigdy drukowane dwa razy;
- `README.md` przebudowany na układ zgodny z pozostałymi wtyczkami ArkSylab, bez bloku statusu wydania i bez numeru wersji w treści, z komendą `aktualizuj` w tabeli i opisie pomocy; sekcje deweloperskie przeniesione do końca tego pliku.

## v1.0.1

Wydanie poprawek komunikatów, echa, pomocy i obsługi GMCP oraz dołączenia bibliotek natywnych do paczki:
- hasło: komunikat o ustawieniu hasła pojawia się raz i dopiero po zakończeniu wyprowadzenia klucza — tak samo przy natywnym module KDF, jak i przy wolniejszym liczeniu w czystym Lua; podczas liczenia wyświetlany jest komunikat o trwaniu obliczeń, a błąd liczenia ma własny komunikat błędu;
- hasło: ponowne podanie tego samego hasła w trakcie aktywnego liczenia nie uruchamia liczenia od nowa, a ponowne użycie tego samego hasła przy zapamiętanym kluczu nie liczy klucza ponownie; `ash` wysłane w trakcie liczenia klucza jest odmawiane z dedykowanym komunikatem zamiast błędnego komunikatu o braku hasła;
- `echo`: domyślnie włączone (`on`) z zachowaniem jawnego wyboru `off` po ponownym uruchomieniu profilu; przy `echo on` w buforze zostają dwie pełne linie — surowa linia z pełnym prefiksem mowy i pod nią linia rozkodowana z tym samym prefiksem (kolorowany jest tylko tekst z markerem), bez usuwania linii; przy `echo off` zostaje jedna pełna linia rozkodowana z prefiksem;
- `/arksylab pomoc` zawiera komendę `/arksylab aktualizuj` i informację o domyślnym `echo on`;
- GMCP: poprawiona wielkość liter nazw pakietów i zdarzeń (`char.info`, `char.options`, `objects.nums`, `objects.data`) odpowiadająca temu, co wysyła serwer Arkadii i jak nazywa zdarzenia Mudlet — dzięki temu ponownie działa wykrywanie rasy dla `dialekt auto`, odczyt zmian `char.options` oraz trwały zapis pliku ustawień postaci na dysku (klucz pochodny nie musi być liczony od nowa po restarcie klienta);
- GMCP: filtr zdarzeń `char.options` ignoruje teraz komunikaty pochodne (`char.options.info`), `dialekt auto` przy nieznanym lustro rasy zgłasza oczekiwanie zamiast przedwcześnie ustawiać człowieka, żądania szerokości uwzględniają scalone opcje, a wtyczka aktywuje moduł `Objects` przez `Core.Supports.Add` bez włączania `Gmcp_msgs` (linie mowy pozostają na zwykłych liniach telnetu i trafiają do triggerów);
- paczka `.mpackage` zawiera teraz natywne biblioteki KDF dla Linux x86_64, Windows x64 oraz macOS (universal2: Intel i Apple Silicon) z nazwami plików zawierającymi sumę SHA-256, co zapobiega blokadom nadpisania `.dll` w Windowsie przy aktualizacji; przy niepowodzeniu załadowania natywnego lub wadliwym manifeście wtyczka automatycznie liczy klucz w czystym Lua;
- weryfikacja CI: kompilacja bibliotek natywnych na trzech systemach oraz test offline na oficjalnych binariach Mudlet 5.0.1 (Linux AppImage, instalator Windows x64, obrazy DMG macOS arm64 i x86_64) potwierdzający załadowanie modułu natywnego z paczki i natychmiastową gotowość klucza.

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

## Budowanie i testy lokalnie

Artefakty powstają w katalogu `dist/` (katalog ignorowany przez git — nie jest commitowany):

```sh
python3 scripts/build_xml.py
python3 scripts/validate_xml.py
python3 scripts/check_metadata.py
python3 scripts/build_mpackage.py
python3 scripts/build_mpackage.py --check
```

Wynikiem są `dist/arkadia_mudlet_arksylab.xml` i `dist/arkadia_mudlet_arksylab.mpackage`. W `.mpackage` trafia
9 wpisów: `config.lua` (bez pola `created`), XML z modułami `package.preload`, plik `LICENSE` oraz pary
`manifest.lua` i binarium z nazwą zawierającą skrót SHA-256 w katalogach `native/linux`, `native/windows`
i `native/macos` (domyślnie z `build/native` lub z katalogu podanego przez `--native-dir`). Przed budowaniem
paczki ze wszystkimi trzema platformami trzeba przygotować te katalogi (robi to automatycznie przepływ
`native-libs.yml` w CI). Wpisy zipa są posortowane z datą `(1980, 1, 1, 0, 0, 0)`, więc dwa buildy na tych
samych plikach wejściowych mają identyczne SHA-256. Stempel daty aktualizuje się poleceniem
`python3 scripts/stamp_build_date.py` przed wydaniem.

```sh
python3 scripts/build_native.py --with-lua
python3 scripts/fetch_library.py
python3 scripts/run_lua_tests.py
node --test tests/node/*.test.mjs
node --test tests/node_cross/*.test.mjs
python3 -m unittest discover -s tests/python -p 'test_*.py'
python3 scripts/check_hygiene.py
```

Zmienne `LUA_BIN` i `NODE_BIN` pozwalają wskazać konkretne binaria interpreterów. Pokrycie linii wykonywalnych
Lua (wymagane 100%):

```sh
LUAC_BIN=/sciezka/do/luac LUA_BIN=/sciezka/do/lua5.1 python3 scripts/measure_coverage.py --min 100
```

Testy natywne na oficjalnym kliencie Mudlet 5.0.1 działają wyłącznie przeciwko lokalnemu serwerowi testowemu
Telnet/GMCP na `127.0.0.1` (bez serwera gry online i bez kontaktu z katalogami wtyczek; `MUDLET_TEST_MODE=1`
wyłącza wewnętrzne sprawdzanie aktualizacji klienta). Uruchomienie pod Linuksem:

```sh
python3 scripts/build_native.py
python3 scripts/build_mpackage.py
ARKSYLAB_MUDLET_BINARY=/sciezka/do/mudlet xvfb-run -a python3 tests/native/test_native_mudlet.py
```

