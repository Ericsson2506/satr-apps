# Aplikacje SATR

[![Testy na Androidzie](https://github.com/Ericsson2506/satr-apps/actions/workflows/android.yml/badge.svg?branch=main)](https://github.com/Ericsson2506/satr-apps/actions/workflows/android.yml)
[![Testy na Windowsie](https://github.com/Ericsson2506/satr-apps/actions/workflows/windows.yml/badge.svg?branch=main)](https://github.com/Ericsson2506/satr-apps/actions/workflows/windows.yml)
[![Testy na webOS](https://github.com/Ericsson2506/satr-apps/actions/workflows/webos.yml/badge.svg?branch=main)](https://github.com/Ericsson2506/satr-apps/actions/workflows/webos.yml)
[![Flutter 3.50](https://img.shields.io/badge/Flutter-3.50-02569B?style=flat&logo=flutter&logoColor=white)](https://flutter.dev)
[![Kotlin](https://img.shields.io/badge/Kotlin-Android-7F52FF?style=flat&logo=kotlin&logoColor=white)](app/android)
[![C++](https://img.shields.io/badge/C%2B%2B-Windows-00599C?style=flat&logo=cplusplus&logoColor=white)](app/windows)
[![Pobierz z Releases](https://img.shields.io/badge/Pobierz-APK_%7C_EXE_%7C_IPK-6741D9?style=flat&logo=github&logoColor=white)](https://github.com/Ericsson2506/satr-apps/releases)
[![Strona SATR](https://img.shields.io/badge/Strona-SATR-1098AD?style=flat)](https://github.com/Ericsson2506/satr-new-generation)

Aplikacje do oglądania streamów z [SATR](https://github.com/Ericsson2506/satr-new-generation), bez dołączonej przeglądarki.

| Platforma | Plik w [Releases](https://github.com/Ericsson2506/satr-apps/releases) | Stan |
| --- | --- | --- |
| [Android](app) | `satr-<wersja>.apk` | Gotowa |
| [Windows](app) | `satr-<wersja>-setup.exe` | Gotowa |
| [webOS](webos) (telewizory LG od 2021 roku) | `satr-<wersja>.ipk` | Gotowa, [instaluje się z komputera](webos/README.md) |

## Wygląd

### Windows

<img src="docs/windows.webp" alt="Dwa streamy obok siebie, z listą streamów na górnej belce">

### Android

<p align="center">
  <img src="docs/android-list.webp" width="260" alt="Lista streamów na żywo">
  &nbsp;&nbsp;
  <img src="docs/android-stream.webp" width="260" alt="Otwarty stream">
</p>

### Telewizor LG

<img src="docs/webos.webp" alt="Lista streamów na telewizorze, z zaznaczonym pierwszym">

## Powiadomienia

Aplikacje dają znać, gdy ktoś zaczyna lub kończy stream. Wyłącza się je w menu konta.

- **Android** czeka na streamy także przy zamkniętej aplikacji i po ponownym uruchomieniu telefonu. Wymaga strony w wersji 1.9.0 lub nowszej. Bez usług Google telefon musi mieć stałe, ciche powiadomienie, które można ukryć w ustawieniach Androida (kategoria „Czekanie na streamy”).
- **Windows** powiadamia, dopóki SATR działa przy zegarze, i uruchamia się razem z systemem. W ustawieniach aplikacji można to wyłączyć, a włączyć powiadomienia o grach innych osób.

## Logi

Gdy coś nie działa, w menu konta wybierz **Pobierz logi**. Plik trafia do pobranych, a adresy i klucze są z niego usunięte. Telefon potrzebuje Androida 10 lub nowszego.

## Gry

Aplikacja Windows rozpoznaje gry ze Steam, Epic Games i GOG oraz kilkadziesiąt innych znanych tytułów, a przy osobie na liście online pokazuje nazwę gry. Wymaga strony w wersji 1.17.0 lub nowszej.

- Przy pierwszej grze pyta, czy pokazywać ją innym. Bez zgody niczego nie wysyła.
- Na stronę trafia tylko klucz gry (numer w sklepie albo nazwa pliku), jej nazwa i czas gry. O innych programach aplikacja nikomu nie mówi.
- Brakującą grę dodasz w **Konto → Ustawienia aplikacji → Dodaj grę**. Inni zobaczą Twoją nazwę. Żeby grę rozpoznawały aplikacje wszystkich, administrator zatwierdza ją na stronie w **Ustawienia → Gry**.

## Udostępnianie jednym przyciskiem

Na Windowsie udostępnianie ekranu zaczyna i kończy skrót klawiszowy z ustawień aplikacji, menu ikony przy zegarze albo polecenie:

```powershell
& "$env:LOCALAPPDATA\Programs\SATR\satr.exe" --share
```

`--share-camera` robi to samo z kamerą. Aplikacja używa ostatnio wybranego ekranu, kamery, jakości i serwera.

### OpenDeck i HubDeck

Wtyczka do [OpenDeck](https://github.com/nekename/OpenDeck) i [HubDeck](https://github.com/Przemotar/hubdeck) ma przyciski **Ekran**, **Kamera** i **Online**. Pierwsze dwa są czerwone, gdy nadajesz, a trzeci pokazuje liczbę osób i streamów. Dodasz je w instalatorze aplikacji albo później w **Konto → Ustawienia aplikacji → Przyciski SATR**, a potem uruchom OpenDeck albo HubDeck ponownie. Opcje widać tylko na komputerze, który ma jeden z tych programów. Przyciski aktualizują się razem z aplikacją.

## Wybór serwera

Gdy strona ma kilka serwerów, okno udostępniania ekranu i kamery ma pole **Serwer**. „Automatycznie” bierze pierwszy, który działa. Aplikacja zapamiętuje wybór.

## Obraz w obrazie

Na Androidzie 8 i nowszym stream przechodzi do małego okna, gdy wyjdziesz z aplikacji podczas oglądania. Robi to też przycisk na górnym pasku streamu. Wyłącza się to w ustawieniach Androida: **Aplikacje → SATR → Obraz w obrazie**.

## Nowe wydanie

1. Podnieś `version` w `app/pubspec.yaml` i `app/lib/version.dart`, dopisz nowości w `app/assets/whats_new.json` i wyślij zmiany na `main`. Aplikacje pokażą je raz po aktualizacji.
2. Opublikuj wydanie z tagiem `v<wersja>`, na przykład `v0.4.0`. Pliki dołączą się same, gdy **Android**, **Windows** i **webOS** w **Actions** przejdą testy.
3. Strona SATR od wersji 1.12.0 pobierze pliki sama w ciągu pół godziny, jeśli to repozytorium jest publiczne. Od razu zrobi to przycisk **Sprawdź teraz** w **Ustawienia → Profil → Aplikacje**. Na starszej stronie podmień tam pliki ręcznie.

Gdy pliki się nie dołączą, uruchom **Actions → Release → Run workflow** i podaj tag.
