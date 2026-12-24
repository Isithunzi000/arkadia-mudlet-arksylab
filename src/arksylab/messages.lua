-- User-facing message catalog ported from pinned arksylab-js messages.js.
-- Pure ASCII texts for in-game display. API: translate(key, params, locale), plural(locale, n, forms).
local M = {}
M.LOCALES = { "en", "pl" }
M.MESSAGES = {
  en = {
    ["colors.list"] = "Colors - open: {open}, keyed: {keyed}",
    ["colors.reset"] = "Colors reset to defaults.",
    ["colors.set"] = "Color set ({which}): {color}",
    ["dialect.auto"] = "Dialect follows the character race: {dialect}.",
    ["dialect.fallback"] = "Auto dialect unavailable; fallback: {dialect}.",
    ["dialect.set"] = "Dialect set to {dialect}.",
    ["echo.status"] = "Raw speech preview: {state}",
    ["error.badColorHex"] = "Malformed color {color}; expected #rrggbb.",
    ["error.keyedNeedsPassphrase"] = "Keyed mode needs a passphrase: /arksylab pass <pass>",
    ["error.keyedDeriving"] = "Key is still being derived, try again shortly - nothing sent.",
    ["error.overLimit"] = "Content too long for {mode} mode: {actual} bytes, limit {max}.",
    ["error.recipientNotFound"] = "No being matching '{recipient}' here.",
    ["error.saveFailed"] = "Could not save setting to disk - change not applied.",
    ["error.unknownCarrier"] = "Unknown speaking command {token}. Valid: {valid}",
    ["error.unknownColorName"] = "Unknown color target {which}. Valid: {valid}",
    ["error.unknownDialect"] = "Unknown dialect. Valid: {valid}",
    ["error.unknownEchoArg"] = "Unknown echo argument {token}. Valid: on, off",
    ["help.full"] = "ArkSylab - syllabic speech camouflage.\n\nSending:\n  as <command> <content>    open mode (PLAINTEXT - a disguise, not a cipher)\n  ash <command> <content>   keyed mode (ChaCha20-Poly1305, shared passphrase)\n  commands: {carriers}\n\nPlugin commands:\n  /arksylab pass <pass>            set the passphrase for this character\n  /arksylab pass reset             clear the passphrase\n  /arksylab dialect auto           dialect from the character race (GMCP)\n  /arksylab dialect <name>         human|elven|gnomish|dwarven|half-elven|ogrish|halfling|mutant\n  /arksylab colors                 list colors\n  /arksylab colors open|keyed      opens the color picker\n  /arksylab colors open|keyed <#rrggbb>   sets the color directly\n  /arksylab colors reset           back to the defaults\n  /arksylab echo                   raw speech preview state\n  /arksylab echo on|off            show raw server line before decoded (2 lines)\n  /arksylab status                 state\n  /arksylab help                   this text",
    ["help.short"] = "Unknown /arksylab command. See /arksylab help.",
    ["help.mudletExtra"] = "Mudlet extras:\n  /arksylab aktualizuj (update)   checks and installs a newer version from GitHub; restart Mudlet afterwards\n  echo on is the default (shows raw server line before decoded line)",
    ["help.width"] = "Screen width:\n  {cmd} {sub}                 screen width status\n  {cmd} {sub} auto           set screen width to {autoValue} (default) so speech lines do not wrap\n  {cmd} {sub} reset          restore original screen width and turn width management off\n  Note: auto disables word wrapping of all game text. Manual width changes are respected and reported.",
    ["pass.reset"] = "Passphrase cleared.",
    ["pass.set"] = "Passphrase set for this character.",
    ["pass.deriving"] = "Deriving key from passphrase, please wait...",
    ["pass.deriveFailed"] = "Failed to derive key from passphrase - key was not set.",
    ["status.line"] = "Passphrase: {passState}; dialect: {dialect}; colors: open {open}, keyed {keyed}",
    ["status.passSet"] = "set",
    ["status.passUnset"] = "not set",
    ["width.already"] = "Screen width is already {value}; auto mode active (original {original} saved).",
    ["width.applied"] = "Screen width auto: set to {value} for single-line decoding (original {original} saved). {cmd} {sub} reset restores it; manual changes are not reverted.",
    ["width.external"] = "Screen width changed outside ArkSylab to {value}. ArkSylab will not revert it this session. {cmd} {sub} auto enables auto again; {cmd} {sub} reset restores original ({original}).",
    ["width.modeAuto"] = "auto (managed)",
    ["width.modeOff"] = "off (manual)",
    ["width.noOriginal"] = "No original screen width saved. Width management is now off; game width left unchanged.",
    ["width.readFailed"] = "Could not read current screen width via GMCP; game width left unchanged. Retry the auto command to try again.",
    ["width.restored"] = "Original screen width restored: {value}. Width management is now off for this character.",
    ["width.status"] = "Screen width - mode: {mode}; current: {current}; saved original: {original}",
    ["width.unavailable"] = "Screen width management is not supported by this profile.",
    ["width.wrapWarn"] = "Warning: screen width other than 0 can wrap lines - ArkSylab may not work correctly. Set width to 0 for reliable decoding.",
  },
  pl = {
    ["colors.list"] = "Kolory - jawny: {open}, haslowy: {keyed}",
    ["colors.reset"] = "Przywrocono domyslne kolory.",
    ["colors.set"] = "Ustawiono kolor ({which}): {color}",
    ["dialect.auto"] = "Dialekt z rasy postaci: {dialect}.",
    ["dialect.fallback"] = "Auto dialekt niedostepne; fallback: {dialect}.",
    ["dialect.set"] = "Ustawiono dialekt: {dialect}.",
    ["echo.status"] = "Podglad surowej wypowiedzi: {state}",
    ["error.badColorHex"] = "Nieprawidlowy kolor {color}; oczekiwano #rrggbb.",
    ["error.keyedNeedsPassphrase"] = "Tryb haslowy wymaga hasla: /arksylab haslo <haslo>",
    ["error.keyedDeriving"] = "Klucz jest jeszcze obliczany, sprobuj za chwile - nic nie wyslano.",
    ["error.overLimit"] = "Za dluga tresc w trybie {mode}: {actual} bajtow, limit {max}.",
    ["error.recipientNotFound"] = "Brak istoty pasujacej do '{recipient}' w tym miejscu.",
    ["error.saveFailed"] = "Nie udalo sie zapisac ustawienia na dysk - zmiana nie zostala zastosowana.",
    ["error.unknownCarrier"] = "Nieznana komenda mowy {token}. Dostepne: {valid}",
    ["error.unknownColorName"] = "Nieznany cel koloru {which}. Dostepne: {valid}",
    ["error.unknownDialect"] = "Nieznany dialekt. Dostepne: {valid}",
    ["error.unknownEchoArg"] = "Nieznany argument echo: {token}. Dostepne: on, off",
    ["help.full"] = "ArkSylab - sylabowy kamuflaz mowy.\n\nWysylka:\n  as <komenda> <tresc>    tryb jawny (JAWNY TEKST - kamuflaz, nie szyfr)\n  ash <komenda> <tresc>   tryb haslowy (ChaCha20-Poly1305, wspolne haslo)\n  komendy: {carriers}\n\nKomendy pluginu:\n  /arksylab haslo <haslo>          ustawia haslo dla tej postaci\n  /arksylab haslo reset            czysci haslo\n  /arksylab dialekt auto           dialekt z rasy postaci (GMCP)\n  /arksylab dialekt <nazwa>        czlowiek|elf|gnom|krasnolud|polelf|ogr|halfling|mutant\n  /arksylab kolory                 lista kolorow\n  /arksylab kolory otwarte|haslowe     otwiera picker kolorow\n  /arksylab kolory otwarte|haslowe <#rrggbb>   ustawia kolor wprost\n  /arksylab kolory reset           przywrocenie wartosci domyslnych\n  /arksylab echo                   stan podgladu surowej wypowiedzi\n  /arksylab echo on|off            pokazuje surowa linie serwera przed odkodowana (2 linie)\n  /arksylab status                 stan\n  /arksylab pomoc                  ten tekst",
    ["help.short"] = "Nieznana komenda /arksylab. Zobacz /arksylab pomoc.",
    ["help.mudletExtra"] = "Mudlet dodatkowo:\n  /arksylab aktualizuj (update)   sprawdza i instaluje nowa wersje z GitHub; po instalacji zrestartuj Mudleta\n  domyslne echo on pokazuje surowa linie serwera przed odkodowana",
    ["help.width"] = "Szerokosc ekranu:\n  {cmd} {sub}                 stan szerokosci ekranu\n  {cmd} {sub} auto           ustawia szerokosc {autoValue} (domyslnie), zeby wypowiedzi nie byly lamane\n  {cmd} {sub} reset          przywraca oryginalna szerokosc i wylacza zarzadzanie szerokoscia\n  Uwaga: auto wylacza zawijanie calego tekstu gry. Reczne zmiany szerokosci sa respektowane i sygnalizowane.",
    ["pass.reset"] = "Wyczyszczono haslo.",
    ["pass.set"] = "Ustawiono haslo dla tej postaci.",
    ["pass.deriving"] = "Trwa obliczanie klucza z hasla, prosze czekac...",
    ["pass.deriveFailed"] = "Nie udalo sie wyliczyc klucza z hasla - haslo nie zostalo przyjete.",
    ["status.line"] = "Haslo: {passState}; dialekt: {dialect}; kolory: jawny {open}, haslowy {keyed}",
    ["status.passSet"] = "ustawione",
    ["status.passUnset"] = "brak",
    ["width.already"] = "Szerokosc ekranu jest juz {value}; tryb auto aktywny (oryginal {original} zapisany).",
    ["width.applied"] = "Szerokosc ekranu auto: ustawiono {value} dla wypowiedzi w jednej linii (oryginal {original} zapisany). {cmd} {sub} reset przywraca oryginal; recznych zmian nie cofam.",
    ["width.external"] = "Szerokosc ekranu zmieniona poza ArkSylab na {value}. ArkSylab nie cofnie jej w tej sesji. {cmd} {sub} auto wlacza ponownie auto; {cmd} {sub} reset przywraca oryginal ({original}).",
    ["width.modeAuto"] = "auto (zarzadzane)",
    ["width.modeOff"] = "off (reczne)",
    ["width.noOriginal"] = "Brak zapisanego oryginalu szerokosci. Zarzadzanie szerokoscia wylaczone; szerokosc w grze bez zmian.",
    ["width.readFailed"] = "Nie udalo sie odczytac biezacej szerokosci przez GMCP; szerokosc w grze bez zmian. Sprobuj ponownie komenda auto.",
    ["width.restored"] = "Przywrocono oryginalna szerokosc ekranu: {value}. Zarzadzanie szerokoscia jest wylaczone dla tej postaci.",
    ["width.status"] = "Szerokosc ekranu - tryb: {mode}; biezaca: {current}; zapisany oryginal: {original}",
    ["width.unavailable"] = "Zarzadzanie szerokoscia ekranu nie jest obslugiwane w tym profilu.",
    ["width.wrapWarn"] = "Ostrzezenie: szerokosc inna niz 0 moze lamac linie - ArkSylab moze nie dzialac poprawnie. Ustaw szerokosc 0.",
  },
}
function M.resolveLocale(locale)
  return locale == "pl" and "pl" or "en"
end

function M.translate(key, params, locale)
  local loc = M.resolveLocale(locale)
  local text = M.MESSAGES[loc][key]
  if text == nil then
    if loc == "pl" then
      text = M.MESSAGES.en[key]
      if text == nil then return nil end
    else
      error("unknown message key: " .. tostring(key), 2)
    end
  end
  return (text:gsub("{(%w+)}", function(name)
    local v = params and params[name]
    if v ~= nil then return tostring(v) end
    return "{" .. name .. "}"
  end))
end

function M.plural(locale, n, forms)
  if M.resolveLocale(locale) == "en" then
    return (n == 1) and forms[1] or forms[2]
  end
  local mod10 = n % 10
  local mod100 = n % 100
  if mod10 == 1 and mod100 ~= 11 then return forms[1] end
  if mod10 >= 2 and mod10 <= 4 and (mod100 < 12 or mod100 > 14) then return forms[2] end
  return forms[3]
end
return M
