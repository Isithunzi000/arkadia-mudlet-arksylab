# ArkSylab

Kamuflaż mowy w sylaby dla klienta Mudlet w grze Arkadia (`https://arkadia.rpg.pl`). Wtyczka zamienia Twoją wypowiedź na sylaby przed wysłaniem do gry, a u odbiorcy z wtyczką odkodowuje je z powrotem na tekst.

- `as` — tryb otwarty: kamuflaż bez hasła. Odczyta go każdy, kto ma wtyczkę.
- `ash` — tryb z hasłem: szyfrowany. Odczyta go tylko osoba ze wspólnym hasłem.

Osoby bez wtyczki widzą w grze same sylaby przy obu trybach. Ustawienia są zapisywane osobno dla każdej postaci.

## Instalacja

### Z paczki mpackage

1. Pobierz [arkadia_mudlet_arksylab.mpackage](https://github.com/Isithunzi000/arkadia-mudlet-arksylab/releases/latest/download/arkadia_mudlet_arksylab.mpackage).
2. W Mudlet otwórz **Package Manager** i załaduj plik `.mpackage`.
3. Wtyczka rejestruje tymczasowe aliasy `as`, `ash` i `/arksylab` oraz jeden tymczasowy trigger wiersza — nie zapisują się do pliku XML profilu i nie powstają duplikaty po restarcie profilu lub odinstalowaniu paczki.

Używaj tylko jednej kopii ArkSylaba naraz — dwie kopie kodują i odbierają mowę dwa razy.

### Aktualizacja

- Wpisz w grze `/arksylab aktualizuj` — komenda pomija limit czasu automatycznego sprawdzania, pobiera paczkę z GitHub Releases, sprawdza ją przed instalacją i instaluje nową w miejsce starej paczki. Po instalacji zrestartuj Mudleta, żeby nowa wersja zaczęła działać.
- Na starcie (po opóźnieniu 10 s, nie częściej niż raz na 8 godzin) wtyczka sama tylko cicho sprawdza statyczny plik wersji na GitHubie i przy nowszej wersji pokazuje powiadomienie — niczego nie pobiera ani nie instaluje automatycznie.

### Wymagania i pliki postaci

- W paczce są dołączone natywne biblioteki wyprowadzania klucza dla Linux x86_64, Windows x64 i macOS (universal2: Intel i Apple Silicon). Gdy natywna biblioteka nie może być załadowana, wtyczka liczy klucz w czystym Lua.
- Ustawienia i hasło zapisują się **osobno dla każdej postaci** w plikach `arksylab_char_<id>.lua` w katalogu profilu Mudlet (`getMudletHomeDir()`), po poznaniu poprawnego `id` postaci z gry. Przed poznaniem `id` wszystkie dane żyją wyłącznie w pamięci i nie są zapisywane na dysk.
- Komunikaty wypisywane przez wtyczkę w grze są czystym ASCII (bez polskich znaków diakrytycznych).

## Wysyłka i odbiór

Po `as` lub `ash` piszesz komendę mowy i treść. Do gry trafia tylko gotowa linia z sylabami, nigdy `as` ani `ash`. Polskie znaki w treści i haśle są zachowane.

Przykłady:

- `as powiedz Cześć wszystkim` — otwarte do wszystkich na lokacji.
- `ash powiedz Tajna wiadomość` — hasłowe (wymaga ustawionego hasła).
- `as szepnij karczmarzowi Jestem w tawernie` — szept do wybranego odbiorcy.
- `as powiedz do karczmarza Psst` — wypowiedź do wybranej osoby.

- **Nośniki i odbiorca:** `powiedz`, `szepnij`, `ppowiedz`, `krzyknij`, `pkrzyknij`, `'` i `"`. Jawny odbiorca obiektu tylko jako `ob_<numer>` (np. `ob_123`) — skróty `@` nie są rozwijane. Przy `szepnij` podaj celownik, przy `powiedz do` dopełniacz; wielowyrazowy opis odmieniony z pokoju wtyczka rozpoznaje także bez wcześniejszego `odmien` i oddziela od treści. Przysłówek (także skrót lub fraza złożona) wpisz na początku w `ppowiedz`, `"` albo `pkrzyknij`; kropka `.` wyłącza domyślny przysłówek. Po samym przysłówku w `pkrzyknij` wymagana jest treść.
- **Limity:** jedna linia, do 1241 bajtów treści przy `as` i 1214 bajtów przy `ash`. Dłuższa treść jest odrzucana przed wysłaniem.
- **Odmowy lokalne** (nic nie idzie do gry; komunikaty dokładnie tak jak w grze):
  - brak treści lub samo `as`/`ash`, brak przysłówka w `pkrzyknij`, `;` lub `#` w przysłówku: `Brak tresci wiadomosci - nic nie wyslano.`;
  - `;` lub `#` w odbiorcy albo nierozpoznany cel wypowiedzi z odbiorcą: `Nie rozpoznano odbiorcy lub brak tresci wiadomosci - nic nie wyslano.`;
  - `ash` bez hasła: `Tryb haslowy wymaga hasla: /arksylab haslo <haslo>`;
  - zbyt długa treść: komunikat `Za dluga tresc w trybie ...` z trybem `jawny` lub `haslowy`, aktualną długością i limitem.
  Wpisuj `as` i `ash` osobno i nie używaj `;` ani `#` w odbiorcy lub przysłówku.
- **Odbiór na ekranie:** sylaby zastępuje marker z dialektem `w ArkSylab dialekt <nazwa>:` (otwarte) lub `w ArkSylab dialekt <nazwa> (haslo):` (hasłowe) i tekst w kolorze. Początek linii zostaje bez zmian. Linia hasłowa bez właściwego hasła oraz zwykła mowa zostają bez podmiany. Odkodowany tekst traktuj jak zwykłą mowę gracza.
- **Bez pytań w tle:** listę obiektów w pomieszczeniu wtyczka bierze pasywnie z GMCP i nigdy sama nie odpytuje gry o odmiany ani nie chowa Twoich komend. Jeśli ręcznie wpiszesz w grze `odmien`, zapamięta pełną tabelę w pamięci na czas sesji — Twoje ręczne `odmien` widać w całości.

## Komendy `/arksylab`

Polecenia z tabeli wpisuj z prefiksem `/arksylab`. Są lokalne — nie trafiają do gry.

| Funkcja | Polska forma |
|---|---|
| Ustaw hasło (może mieć spacje) | `haslo <hasło>` |
| Skasuj hasło | `haslo reset` |
| Dialekt auto lub ręczny | `dialekt auto`, ręcznie `dialekt <nazwa>` |
| Lista kolorów i kody | `kolory` |
| Okno jednego koloru | `kolory otwarte` lub `kolory haslowe` |
| Kolor kodem i powrót do domyślnych | `kolory otwarte #35c4ff` lub `kolory haslowe #b48cff`, domyślne: `kolory reset` |
| Stan i tryby szerokości | `szerokosc`, `szerokosc auto` lub `szerokosc reset` |
| Podgląd surowej linii z sylabami | `echo`, `echo on` lub `echo off` |
| Stan wtyczki | `status` |
| Pomoc | `pomoc` |
| Aktualizacja wtyczki z GitHuba | `aktualizuj` |

Pełna pomoc z grą jest też pod `/arksylab pomoc` — zawiera blok o aktualizacji: `/arksylab aktualizuj` pobiera i instaluje nowszą wersję z GitHub Releases po sprawdzeniu paczki, a po instalacji restartujesz Mudleta.

- **Dialekt:** ręcznie `czlowiek`, `elf`, `polelf`, `ogr`, `gnom`, `krasnolud`, `halfling`, `mutant`. `auto` dobiera dialekt do rasy postaci z danych GMCP. Ustawienie lub zmiana dialektu wypisuje `Ustawiono dialekt: <nazwa>.` (także przy ręcznym `dialekt auto` ze znaną rasą i przy odpowiedzi GMCP w oknie 3 s, nawet dla `czlowiek`). Gdy auto nie ustali rasy w 3 s albo dostanie nieznaną rasę w odpowiedzi, wypisuje `Auto dialekt niedostepne; fallback: czlowiek.` i ustawia `czlowiek`; każda kolejna nieudana próba ręczna ponawia ten komunikat. Późna znana rasa po nieudanym auto zmienia dialekt i wypisuje nową nazwę tylko wtedy, gdy faktycznie zmienia dialekt. Ręczny wybór wygrywa z `auto` — późniejsze pakiety z rasą nie zmieniają ręcznego wyboru i nic nie wypisują w tle. Start z zapisanym trybem ręcznym pokazuje jeden komunikat z bieżącym dialektem.
- **Kolory:** domyślne `#35c4ff` (otwarty) i `#b48cff` (hasłowy). `/arksylab kolory` otwiera okno kolorów Geyser z 24 próbkami i podglądem dwóch przykładowych linii. Poprawny kod `#rrggbb` zapisuje się od razu.
- **Podgląd echa (`echo`):** `on` (domyślnie) pokazuje surową linię z sylabami i pod nią odkodowaną — dwie pełne linie z tym samym początkiem. `echo off` daje jedną odkodowaną, a samo `echo` pokazuje stan bez przełączania.
- **Szerokość ekranu:** szerokość inna niż 0 łamie długie sylaby i psuje ich odczyt. `szerokosc auto` ustawia raz na sesję `opcje szerokosc 0`, pamiętając pierwotną wartość; `szerokosc reset` ją przywraca i wyłącza zarządzanie. Ręcznych zmian szerokości w sesji wtyczka nie cofa, tylko ostrzega o łamaniu linii.

## Ostrzeżenia

1. **`as` to kamuflaż, nie szyfr.** Każdy z wtyczką lub samą biblioteką odczyta sylaby otwarte.
2. **Hasło jest zapisane lokalnie na komputerze.** W plikach `arksylab_char_<id>.lua` w katalogu profilu Mudlet (gdy postać ma już znane `id`) oraz w lokalnej historii poleceń klienta po wpisaniu `/arksylab haslo <hasło>` można je odczytać osobiście. Wtyczka hasła nie wypisuje ani nie wysyła do gry i nie przenosi na inny komputer. Osoba z dostępem do Twojego komputera może przeczytać pliki profilu.
3. **Brak weryfikacji nadawcy.** Kto zna hasło, może podszywać się pod inną osobę, a kto wcześniej zapisał przechwycone linie i później pozna hasło — odczyta je później.
4. **Zawinięte linie.** Wypowiedzi podzielonej na kilka linii wtyczka nie skleja — zostawia ją w oryginale.

## Licencja

Wtyczka ArkSylab jest na licencji **GNU Affero General Public License v3** (**AGPL-3.0**) — pełny tekst w pliku `LICENSE`. Dołączona biblioteka `arksylab-js` jest na licencji **MIT**.
