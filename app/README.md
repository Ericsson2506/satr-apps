# SATR na Androida i Windows

Natywna aplikacja we Flutterze. Obraz odtwarza przez WebRTC, bez przeglądarki w środku.

- logowanie przez stronę: przeglądarka otwiera się z gotowym kodem, a hasło nie trafia do aplikacji
- streamy na żywo z ikonami osób i serwerów
- pełny ekran, wyciszanie i powiększanie obrazu
- po zerwaniu połączenia obraz wraca sam
- Windows: kilka streamów obok siebie w jednym oknie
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
