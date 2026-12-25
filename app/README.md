# SATR na Androida

Natywna aplikacja we Flutterze. Obraz odtwarza przez WebRTC, bez przeglądarki w środku.

- logowanie przez stronę: przeglądarka otwiera się z gotowym kodem, a hasło nie trafia do aplikacji
- lista streamów na żywo z ikonami osób i serwerów
- odtwarzanie na pełnym ekranie, wyciszanie i powiększanie dwoma palcami
- skaner kodu QR do logowania telewizora
- po zerwaniu połączenia obraz wraca sam

## Instalacja

1. Na GitHubie otwórz **Actions → Android**, wejdź w najnowszy udany przebieg i pobierz `satr-android`.
2. Rozpakuj plik i otwórz `app-release.apk` na telefonie. Android poprosi o zgodę na instalowanie z tego źródła.

Wersje testowe są podpisywane za każdym razem innym kluczem. Przed instalacją nowszej usuń poprzednią.

## Praca nad aplikacją

Potrzebny jest Flutter 3.50.4 i Android SDK.

```bash
flutter test
```

```bash
flutter run --dart-define=SERVER=https://adres-strony
```

Strona musi mieć wersję 1.2.0 lub nowszą.
