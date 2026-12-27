# SATR na telewizory LG

Aplikacja do oglądania streamów na telewizorach LG z webOS 6 lub nowszym, czyli od modeli z 2021 roku. Wymaga strony SATR w wersji 1.13.0 lub nowszej.

## Instalacja

1. Na telewizorze zainstaluj **Developer Mode** z LG Content Store. Zaloguj się kontem [LG Developer](https://webostv.developer.lge.com/), włącz **Dev Mode Status**, a po restarcie telewizora **Key Server**.
2. Na komputerze w tej samej sieci zainstaluj [Dev Manager](https://github.com/webosbrew/dev-manager-desktop/releases) i dodaj telewizor. Potrzebny będzie adres IP i passphrase z ekranu Developer Mode.
3. Pobierz plik `satr-<wersja>.ipk` z [Releases](https://github.com/Ericsson2506/satr-apps/releases), wybierz w Dev Manager instalację z pliku i wskaż go.
4. Otwórz **SATR** na telewizorze i zeskanuj kod QR telefonem.

Nową wersję instaluje się tak samo, bez usuwania starej. Logowanie zostaje.

Tryb deweloperski ma ograniczony czas. Gdy się skończy, telewizor usuwa aplikację, więc przedłużaj go w aplikacji **Developer Mode**.

## Pilot

| Przycisk | Na liście | Podczas oglądania |
| --- | --- | --- |
| Strzałki | Wybór streamu | W lewo i w prawo zmieniają stream, w górę i w dół pokazują pasek |
| CH +/− | | Zmienia stream |
| OK | Otwiera stream | Pokazuje lub chowa pasek |
| Wstecz | Wychodzi z aplikacji | Wraca do listy |

Wskaźnik pilota Magic też działa.

## Budowanie na komputerze

Potrzebny jest Node.js 22 lub nowszy.

```bash
npm ci
```

```bash
npm run package
```

Plik pojawi się w folderze `dist`. Zmienna `SERVER` zmienia adres strony, na przykład `SERVER=http://127.0.0.1:4004`.
