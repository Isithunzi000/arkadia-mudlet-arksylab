# arkadia-mudlet-arksylab

Plugin ArkSylab (sylabowy kamuflaż mowy) dla klienta Arkadia MUD **Mudlet**.

Protokół jest portowany z biblioteki `arksylab-js` przypiętej w pliku `LIBRARY-PIN.json`
do tagu `v1.2.0` (commit oraz suma SHA-256 archiwum są weryfikowane przy pobieraniu).
Rdzeń protokołu działa na czystym Lua 5.1.5; kryptoanaliza słowa hasłowego (scrypt)
używa wariantu A (natywny moduł C z weryfikacją SHA-256 przed załadowaniem) z automatycznym
fallbackiem na wariant B (czysty Lua liczony w małych porcjach bez blokowania interfejsu).

## Stan

Etap 2 ukończony: czysty rdzeń protokołu w `src/arksylab/` oraz warstwa logiki adaptera
w `src/arksylab/adapter/` (stan postaci, automatyczny dialekt, bierna pamięć odmiany,
bieżące obiekty z GMCP, wysyłka `as`/`ash`, odbiór i podmiana linii, komendy `/arksylab`,
kontroler szerokości ekranu i cykl życia sesji postaci `runtime`). Logika jest testowana
zestawami Lua, Python i Node oraz testami krzyżowymi względem niezmienionych źródeł JS.
Integracja z interfejsem i eventami Mudlet 5.0.1 oraz paczka `.mpackage` należą do Etapu 3.
Pierwsza wersja paczki to będzie `1.0.0` — zostanie wydana dopiero po integracji z Mudletem
i testach na oficjalnym binarium Mudlet 5.0.1. Paczka nie jest jeszcze publikowana w katalogach.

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
