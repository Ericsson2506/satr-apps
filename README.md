# Aplikacje SATR

Aplikacje do oglądania streamów z [SATR](https://github.com/Ericsson2506/satr-new-generation), bez dołączonej przeglądarki.

| Platforma | Plik w [Releases](https://github.com/Ericsson2506/satr-apps/releases) | Stan |
| --- | --- | --- |
| [Android](app) | `satr-<wersja>.apk` | Gotowa |
| [Windows](app) | `satr-<wersja>-setup.exe` | Gotowa |
| [webOS](webos-test) (telewizory LG) | `satr-<wersja>-webos-test.ipk` | Tylko test, sprawdza, co obsługuje telewizor |

## Nowe wydanie

1. Podnieś `version` w `app/pubspec.yaml` i wyślij zmiany na `main`.
2. Poczekaj, aż **Android** i **Windows** w **Actions** skończą się powodzeniem.
3. Opublikuj wydanie z tagiem `v<wersja>`, na przykład `v0.3.0`. Pliki dołączą się same po około minucie.
4. Na stronie SATR podmień pliki w **Ustawienia → Profil → Aplikacje**.

Gdy pliki się nie dołączą, uruchom **Actions → Release → Run workflow** i podaj tag.
