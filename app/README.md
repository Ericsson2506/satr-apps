# SATR na Androida i Windows

Natywna aplikacja we Flutterze. Obraz odtwarza przez WebRTC, bez przeglądarki w środku.

- logowanie przez stronę: przeglądarka otwiera się z gotowym kodem, a hasło nie trafia do aplikacji
- streamy na żywo z ikonami osób i serwerów
- pełny ekran, wyciszanie i powiększanie obrazu
- po zerwaniu połączenia obraz wraca sam
- Windows: kilka streamów obok siebie w jednym oknie albo każdy w osobnym
- Windows: udostępnianie ekranu lub okna do 60 kl./s, z dźwiękiem
- Android: udostępnianie ekranu, na Androidzie 10 i nowszym także z dźwiękiem gier i filmów
- stream z kamery i mikrofonu, na telefonie z przedniej lub tylnej kamery (strona 1.10.0 lub nowsza)
- lista osób online i oglądających stream (strona 1.7.0 lub nowsza)
- pytanie o aktualizację, gdy na stronie jest nowsza wersja
- Android: skaner kodu QR do logowania telewizora

## Instalacja

Pobierz plik ze strony SATR (**Ustawienia → Profil → Aplikacje**) albo z [Releases](https://github.com/Ericsson2506/satr-apps/releases).

- **Android:** otwórz `.apk`. Telefon poprosi o zgodę na instalowanie z tego źródła.
- **Windows:** otwórz instalator. Nie ma on płatnego podpisu, więc Windows może go zatrzymać: wybierz **Więcej informacji → Uruchom mimo to**. Uprawnienia administratora nie są potrzebne.

## Windows: kilka streamów

Kliknij streamy na górnym pasku. Dźwięk ma na początku tylko pierwszy.

| Skrót | Działanie |
| --- | --- |
| Podwójne kliknięcie | Jeden stream na cały ekran |
| `F` | Wszystkie streamy na cały ekran |
| `Esc` | Powrót do okna |

Pasek chowa się, gdy oglądasz. Wraca, gdy dotkniesz myszą górnej krawędzi okna.

## Windows: udostępnianie ekranu

Kliknij ikonę ekranu na pasku, wybierz ekran lub okno, rozdzielczość, płynność i jakość. Potrzebna jest rola streamera lub wyższa i strona w wersji 1.6.0 lub nowszej. Ponowne kliknięcie ikony pokazuje, ile klatek i danych naprawdę wychodzi.

Obraz H.264 koduje karta graficzna, tak jak w OBS, więc gra ma więcej mocy procesora. Gdy karta jest zajęta albo zawiedzie, SATR sam przechodzi na procesor. Okno udostępniania pokazuje, co akurat koduje, a w Menedżerze zadań widać to na wykresie **Video Encode**. Zmienna środowiskowa `SATR_VIDEO_ENCODER=software` wyłącza kodowanie na karcie.

Do tego SATR ma własną `libwebrtc.dll`, złożoną przez [windows/webrtc/build.ps1](windows/webrtc/build.ps1) z oficjalnych części. Bez niej aplikacja też się zbuduje, ale będzie kodować procesorem.

Ikona SATR jest zawsze przy zegarze. Windows chowa nowe ikony pod strzałką `^`, skąd można ją przeciągnąć na pasek. Przycisk X tylko chowa okno, a udostępnianie trwa dalej. Prawy przycisk na ikonie pokazuje okno, kończy udostępnianie i zamyka SATR.

## Android: udostępnianie ekranu

Dotknij ikony ekranu na górze listy. Android zapyta o zgodę przy każdym udostępnianiu. Mikrofon jest wyłączony, choć zgoda na dźwięk nazywa się nagrywaniem. Niektóre aplikacje nie pozwalają przechwytywać swojego dźwięku lub obrazu, wtedy jest cisza albo czarny ekran. Udostępnianie zakończysz w aplikacji albo w powiadomieniu.

## Kamera

Kliknij ikonę ekranu i wybierz **Kamera**. Najpierw widać podgląd, a stream rusza dopiero po kliknięciu **Zacznij stream**. Na Windowsie wybierzesz kamerę i mikrofon z listy, na telefonie kamerę przełączysz także w trakcie streamu.

Na telefonie stream trwa dalej po przejściu do innej aplikacji. Naraz można nadawać ekran albo kamerę, oba jednocześnie działają tylko na stronie.

## Aktualizacje

Aplikacja pyta, gdy na stronie w **Ustawienia → Profil → Aplikacje** jest nowsza wersja. Sprawdzić ją można też w menu konta. Przy nowym wydaniu zmień wersję w `pubspec.yaml` i `lib/version.dart`.

## Praca nad aplikacją

Potrzebny jest Flutter 3.50.4 oraz Android SDK albo Visual Studio z obsługą C++.

```bash
flutter test
```

```bash
flutter run --dart-define=SERVER=https://adres-strony
```

Strona musi mieć wersję 1.2.0 lub nowszą.

### Podpis na Androidzie

GitHub podpisuje aplikację stałym kluczem z sekretów `ANDROID_KEYSTORE` (plik PKCS12 w base64, alias `satr`) i `ANDROID_KEYSTORE_PASSWORD`. Bez nich powstaje plik `satr-<wersja>-test.apk`, którego nie da się zaktualizować bez odinstalowania. Zgubionego klucza nie można odtworzyć.
