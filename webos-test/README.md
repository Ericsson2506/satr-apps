# Test telewizora LG

Sprawdza, czy telewizor odtworzy stream przez WebRTC i LL-HLS oraz jak płynnie. Od wyniku zależy, jak powstanie właściwa aplikacja na webOS.

## Instalacja

1. Na telewizorze zainstaluj **Developer Mode** z LG Content Store. Zaloguj się kontem [LG Developer](https://webostv.developer.lge.com/), włącz **Dev Mode Status**, a po restarcie telewizora **Key Server**.
2. Na komputerze w tej samej sieci zainstaluj [Dev Manager](https://github.com/webosbrew/dev-manager-desktop/releases) i dodaj telewizor. Potrzebny będzie adres IP i passphrase z ekranu Developer Mode.
3. W Dev Manager wybierz instalację z pliku i wskaż plik `.ipk`.

Plik `.ipk` zbudujesz na GitHubie: **Actions → webOS test → Run workflow**. Wklej tam link udostępniania, a na telewizorze nie trzeba będzie go wpisywać. Gotowy plik jest w **Artifacts** po zakończeniu.

## Test

1. Uruchom nadawanie i utwórz na stronie link udostępniania do tego streamu.
2. Otwórz aplikację **StreamPortal Test**. Pierwsze trzy testy ruszą same.
3. Wybierz **Sprawdź stream**. Każdy sposób odtwarzania trwa około 20 sekund. Patrz, czy obraz jest płynny, i sprawdź dźwięk.
4. Zrób zdjęcie tabeli z wynikami.

Przycisk Wstecz przerywa test.

## Wyniki

| Wynik | Co oznacza |
| --- | --- |
| Stream: WebRTC działa płynnie | Najlepszy przypadek, opóźnienie zwykle poniżej sekundy |
| Stream: LL-HLS, błąd 401 | Strona nie przepuszcza jeszcze LL-HLS. To znane ograniczenie wersji 1.1.0 |
| Stream: LL-HLS, błąd 404 | LL-HLS nie jest włączone w OvenMediaEngine |

## Budowanie na komputerze

Potrzebny jest Node.js 20 lub nowszy.

```bash
npm ci
```

```bash
npm run package
```

Plik pojawi się w folderze `dist`. Zmienna `LINK` wpisuje do aplikacji link udostępniania.
