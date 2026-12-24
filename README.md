# ArkSylab dla Mudleta

Sylabowy kamuflaż mowy (ArkSylab) dla klienta **Mudlet** na grze **Arkadia MUD** (`https://arkadia.rpg.pl`).
Port protokołu z biblioteki `arksylab-js` przypiętej do tagu `v1.2.0` (weryfikowany commit i suma SHA-256
archiwum w `LIBRARY-PIN.json`) oraz logiki adaptera wtyczek www/Dargoth.

> **Status projektu:** bieżąca wersja to `1.0.1` (tag `v1.0.1`), publikowana jako GitHub Release
> `ArkSylab v1.0.1` w tym repozytorium, po przejściu testów jednostkowych, pokrycia 100% oraz testów
> na oficjalnym binarium Mudlet 5.0.1. Paczka nie jest publikowana w zewnętrznych katalogach wtyczek.

## O wtyczce

ArkSylab koduje treść wypowiedzi w sekwencje sylab (jawny kanał `as` lub hasłowy `ash` z kluczem scrypt
i szyfrem ChaCha20-Poly1305) i podmienia odebrane linie szyfru na czytelny tekst z markerem dialektu.

- Nośniki mowy: `szepnij`, `powiedz`, `krzyknij`, `ppowiedz`, `pkrzyknij`, `'` i `"` zgodnie z profilem Arkadii.
- Jawny odbiorca obiektu tylko jako `ob_<numer>` (np. `ob_123`); skróty `@` nie są rozwijane.
- Obiekty w pomieszczeniu pobierane wyłącznie pasywnie z GMCP (`objects.nums`, `objects.data` — serwer Arkadii
  wysyła nazwy pakietów małymi literami, a wtyczka włącza moduł `Objects` komunikatem `Core.Supports.Add`)
  — zero komend do gry i zero odpytywania w tle w celu pozyskania listy obiektów.
- Pasywna pamięć odmian z linii ręcznie wpisanego `odmien` — wtyczka sama nie wysyła `odmien` i nigdy nie
  ukrywa tych linii na ekranie.
- Dialekt automatyczny z rasy postaci (`char.info`) lub ręczny, 8 dialektów Arkadii; do czasu poznania
  rasy z GMCP wtyczka zgłasza oczekiwanie na dane zamiast zgadywać dialekt człowieka.
- Domyślne kolory tekstu: jawny `#35c4ff`, hasłowy `#b48cff`; okno Geyser z 24 próbkami i podglądem dwóch
  syntetycznych linii.
- Komunikaty wtyczki w grze są czysto ASCII (bez polskich znaków diakrytycznych).

## Instalacja

1. Pobierz z GitHub Releases plik `arkadia_mudlet_arksylab.mpackage` (stała nazwa bez numeru wersji) z wydania
   `ArkSylab v1.0.1`: `https://github.com/Isithunzi000/arkadia-mudlet-arksylab/releases/tag/v1.0.1`.
2. W Mudlet otwórz **Package Manager** i załaduj plik `.mpackage`.
3. Po załadowaniu wtyczka rejestruje jeden tymczasowy trigger wiersza oraz tymczasowe aliasy `as`, `ash` i `/arksylab`.
   Są to elementy tymczasowe Mudleta: nie są zapisywane do pliku XML profilu i są usuwane przy przeładowaniu,
   odinstalowaniu paczki oraz wyjściu z klienta, bez tworzenia duplikatów po restarcie profilu.

Ustawienia są zapisywane **osobno dla każdej postaci** (po poznaniu dodatniego `id` postaci z `char.info`)
w plikach `arksylab_char_<id>.lua` bezpośrednio w katalogu profilu Mudlet (`getMudletHomeDir()`).
Przed poznaniem `id` postaci wszystkie ustawienia i hasło żyją wyłącznie w pamięci RAM i nie są zapisywane na dysk.

## Komendy

Wszystkie komendy lokalne zaczynają się od `/arksylab` i nie są wysyłane do serwera gry. Lokalne `as` i `ash`
są przechwytywane przez aliasy paczki: do gry wychodzi wyłącznie gotowa zakodowana linia wysłana przez `send(cmd, false)`
(bez lokalnego echa surowego szyfru).

- Wysyłka:
  - `as <treść lub odbiorca i treść>` — wypowiedź jawna (`powiedz`, `'`, `krzyknij`, `szepnij`, `ppowiedz` / `"` z przysłówkiem przed `do`, `pkrzyknij <przysłówek> <treść>`);
  - `ash <treść lub odbiorca i treść>` — wypowiedź z hasłem (wymaga ustawionego hasła i zakończonego wyprowadzenia klucza; podczas liczenia klucza wysyłka jest odmawiana z osobnym komunikatem);
  - `ob_<numer>` jako pierwszy token celu — jawny numer obiektu.
- Hasło:
  - `/arksylab haslo <hasło>` (EN: `/arksylab pass <hasło>`) — ustawia hasło i wyprowadza klucz dla bieżącej postaci; komunikat o ustawieniu hasła pojawia się raz, dopiero po gotowym kluczu (przy liczeniu w Lua najpierw pojawia się komunikat o trwającym wyprowadzeniu), a ponowne podanie tego samego hasła w trakcie liczenia nie uruchamia go od nowa;
  - `/arksylab haslo reset` — usuwa hasło i klucz pochodny z RAM i magazynu postaci.
- Dialekt:
  - `/arksylab dialekt` lub `/arksylab dialekt auto` (EN: `dialect`) — tryb automatyczny według rasy z `char.info`;
  - `/arksylab dialekt czlowiek|elf|polelf|ogr|gnom|krasnolud|halfling|mutant` — ręczny wybór dialektu.
- Kolory:
  - `/arksylab kolory` — wypisuje aktualne kolory i otwiera okno Geyser;
  - `/arksylab kolory otwarte` lub `/arksylab kolory haslowe` (EN: `open`, `keyed`) — otwiera okno dla wskazanego celu;
  - `/arksylab kolory otwarte #rrggbb` / `/arksylab kolory haslowe #rrggbb` — ustawia kolor bez otwierania okna (nieprawidłowy hex jest odrzucany z komunikatem);
  - `/arksylab kolory reset` — przywraca domyślne kolory.
- Szerokość ekranu:
  - `/arksylab szerokosc` — status; `/arksylab szerokosc auto` — tryb automatyczny szerokości `0` (dla jednolinijkowego dekodowania);
  - `/arksylab szerokosc reset` — przywraca zapamiętaną pierwotną szerokość i wyłącza zarządzanie dla postaci;
  - częściowe `char.options` bez `screen_width` oraz zdarzenia innych pakietów (np. `char.options.info`) są ignorowane; wtyczka nie cofa ręcznych zmian szerokości dokonanych poza nią.
- Podgląd surowej linii i pozostałe:
  - `/arksylab echo [on|off]` — włącza/wyłącza pokazywanie surowej wypowiedzi razem z rozkodowaną (domyślnie `on`); przy `echo on` w buforze zostają dwie linie: pełna linia surowa z prefiksem (`Mowisz:`, `Szepczesz do ...`, `Krzyczysz` itd.) oraz pełna linia rozkodowana z tym samym prefiksem, a przy `echo off` jedna linia z prefiksem — bez usuwania linii z bufora; nie zmienia opcji serwerowej `echo` w grze;
  - `/arksylab status`, `/arksylab pomoc` (EN: `help`) — lista komend zawiera także aktualizację i informację o domyślnym `echo on`;
  - `/arksylab aktualizuj` (EN: `/arksylab update`) — pobranie, weryfikacja i instalacja najnowszej paczki z GitHub Releases; po zakończeniu instalacji wymagany jest restart Mudleta.

## Wymagania

- Klient Mudlet; docelowy i testowany w wydaniu jest **Mudlet 5.0.1** (minimalna wersja dla aktualizatora to 4.6).
- Włączony GMCP na koncie postaci — wtyczka korzysta z pakietów `char.info`, `char.options`, `objects.nums` i `objects.data` (zdarzenia `gmcp.char.*` / `gmcp.objects.*` w Mudlet).
- Dla okna wyboru kolorów biblioteka Geyser (wbudowana w standardową dystrybucję Mudlet). Gdy Geyser jest
  niedostępny, komendy hex działają nadal, a komenda okna wypisuje lokalną wskazówkę.

## Ograniczenia platformowe

- Rdzeń działa na czystym Lua 5.1 zgodnym z interpreterem Mudlet (LuaJIT). Długie hasła i limity ramek są
  identyczne jak w rdzeniu `arksylab-js` `v1.2.0`.
- Wyprowadzanie klucza (`scrypt`) używa wariantu A (natywny moduł C ładowany tylko po weryfikacji sumy SHA-256
  z manifestu, rozmiaru i wektora testowego) lub wariantu B (czysty Lua liczony w małych porcjach przez timery,
  bez zamrażania interfejsu), gdy moduł natywny nie jest dostępny dla danej platformy lub nie przejdzie
  któregokolwiek etapu ładowania.
- Paczka `.mpackage` zawiera skompilowane moduły natywne dla trzech systemów: Linux x86_64 (`.so` zgodny
  z glibc 2.35+), Windows x64 (`.dll`) oraz macOS Intel i Apple Silicon (`.dylib` universal2, podpis ad-hoc,
  minimalna wersja systemu 11.0). Nazwa pliku modułu zawiera skrót jego sumy SHA-256, dzięki czemu aktualizacja
  nie nadpisuje pliku `.dll` aktualnie załadowanego w pamięci przez Windows.
- Oba warianty wyprowadzania klucza dają identyczny klucz i oba pokazują ten sam komunikat końcowy po
  zakończeniu obliczeń; pamiętany klucz pochodny dla danego hasła pozwala pominąć ponowne liczenie.
- W losowości wykorzystywane jest wyłącznie kryptograficzne źródło systemowe (`random_bytes` natywnego modułu
  lub `/dev/urandom`); brak bezpiecznego źródła losowości powoduje czystą odmowę wysyłki z komunikatem, nigdy
  fallback na generator pseudolosowy.
- Pole linii mowy nie jest filtrowane po kolorze ANSI; rozkodowana treść wstawiana jest do bufora jako zwykły
  tekst (bez interpretacji HTML czy kodów kolorów z payloadu).
- Okno kolorów Geyser: 24 próbki (z oboma kolorami domyślnymi), dwa syntetyczne podglądy, przełącznik celu
  „otwarty”/„hasło”, tekst nieprzezroczysty bez suwaka alfa, `fgColor` ustawiane przed `echo`.

## Aktualizacje

Aktualizator stosuje się do konwencji rodziny wtyczek:

- Na starcie paczki (opóźnienie 10 s) wykonywany jest **cichy** odczyt statycznego pliku `latest.json` z
  GitHub Releases (`releases/latest/download/latest.json`, bez zapytań do `api.github.com` i jego limitów anonimowych).
- Auto-sprawdzenie ma próg odstępu **8 godzin** (cache w pliku `arkadia_mudlet_arksylab_update_cache.lua`
  w katalogu profilu). Gdy nowa wersja istnieje, gracz otrzymuje **wyłącznie powiadomienie** — nic nie jest
  pobierane ani instalowane samoczynnie.
- Ręczna komenda `/arksylab aktualizuj` pomija próg czasowy, pobiera `arkadia_mudlet_arksylab.mpackage` z
  wydania o danym tagu i przed instalacją sprawdza ją (`verifyPkg`: nagłówek `PK`, rekord końca archiwum EOCD
  i obecność nazwy własnego XML). Plik nieprzechodzący weryfikacji jest usuwany.
- Instalacja pobiera paczkę z GitHub Releases, usuwa starą paczkę `arkadia_mudlet_arksylab`, instaluje nową
  po sekundzie i prosi o restart Mudleta — aktualizacja w pełni zaczyna obowiązywać po restarcie klienta.

## Licencja

GNU Affero General Public License w wersji 3 (AGPL-3.0) — pełny tekst licencji znajduje się w pliku `LICENSE`.

## Budowanie paczki lokalnie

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
`manifest.lua` i binarium z nazwą zawierającą skrót SHA-256 w katalogach
`native/linux`, `native/windows` i `native/macos` (domyślnie z `build/native` lub z katalogu podanego przez `--native-dir`). Przed budowaniem
paczki ze wszystkimi trzema platformami trzeba przygotować te katalogi (robi to automatycznie przepływ
`native-libs.yml` w CI). Wpisy zipa są posortowane z datą `(1980, 1, 1, 0, 0, 0)`, więc dwa buildy na tych
samych plikach wejściowych mają identyczne SHA-256.
Stempel daty aktualizuje się poleceniem `python3 scripts/stamp_build_date.py` przed wydaniem.

## Uruchamianie testów lokalnie

```sh
python3 scripts/build_native.py --with-lua
python3 scripts/fetch_library.py
python3 scripts/run_lua_tests.py
node --test tests/node/*.test.mjs
node --test tests/node_cross/*.test.mjs
python3 -m unittest discover -s tests/python -p 'test_*.py'
python3 scripts/check_hygiene.py
```

Zmienne `LUA_BIN` i `NODE_BIN` pozwalają wskazać konkretne binaria interpreterów.

Pokrycie linii wykonywalnych Lua (wymagane 100%, liczone z instrukcji `luac` i haków linii PUC Lua 5.1.5):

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

Testy jednostkowe Lua modelują regułę Mudleta 5.0.1, w której `killTrigger` i `killAlias` usuwają wyłącznie
elementy tymczasowe.
