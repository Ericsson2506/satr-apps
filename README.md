# Aplikacje SATR

Aplikacje do oglądania streamów z [SATR](https://github.com/Ericsson2506/satr-new-generation), bez dołączonej przeglądarki.

| Platforma | Plik w [Releases](https://github.com/Ericsson2506/satr-apps/releases) | Stan |
| --- | --- | --- |
| [Android](app) | `satr-<wersja>.apk` | Gotowa |
| [Windows](app) | `satr-<wersja>-setup.exe` | Gotowa |
| [webOS](webos-test) (telewizory LG) | `satr-<wersja>-webos-test.ipk` | Tylko test, sprawdza, co obsługuje telewizor |

## Wygląd

### Windows

<img src="docs/windows.webp" alt="Dwa streamy obok siebie, z listą streamów na górnej belce">

### Android

<p align="center">
  <img src="docs/android-list.webp" width="260" alt="Lista streamów na żywo">
  &nbsp;&nbsp;
  <img src="docs/android-stream.webp" width="260" alt="Otwarty stream">
</p>

## Powiadomienia

Aplikacje dają znać, gdy ktoś zaczyna lub kończy stream. Wyłącza się je w menu konta.

- **Android** czeka na streamy także przy zamkniętej aplikacji i po ponownym uruchomieniu telefonu. Wymaga strony w wersji 1.9.0 lub nowszej. Bez usług Google telefon musi mieć stałe, ciche powiadomienie, które można ukryć w ustawieniach Androida (kategoria „Czekanie na streamy”).
- **Windows** powiadamia, dopóki SATR działa przy zegarze.

## Nowe wydanie

1. Podnieś `version` w `app/pubspec.yaml` i wyślij zmiany na `main`.
2. Opublikuj wydanie z tagiem `v<wersja>`, na przykład `v0.4.0`. Pliki dołączą się same, gdy **Android** i **Windows** w **Actions** przejdą testy.
3. Na stronie SATR podmień pliki w **Ustawienia → Profil → Aplikacje**.

Gdy pliki się nie dołączą, uruchom **Actions → Release → Run workflow** i podaj tag.
