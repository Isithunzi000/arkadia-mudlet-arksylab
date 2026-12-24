# Wydania paczki ArkSylab dla Mudleta

Notatki poniżej są pobierane automatycznie przez workflow wydania do opisu GitHub Release.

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
