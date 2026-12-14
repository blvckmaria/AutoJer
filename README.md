# AutoJer

**Tangkap. Pindah. Terus ke Drive.**

AutoJer ialah aplikasi universal **iPhone** dan **iPad** (iOS/iPadOS 17+, SwiftUI tulen tanpa sebarang pustaka luar) untuk jurugambar acara dan studio di Malaysia. Ia menerima foto dan video daripada **kamera Sony α6400** (melalui kabel USB-C) atau **kamera iPhone/iPad** itu sendiri, menyimpannya setempat terlebih dahulu supaya tiada fail sesekali hilang, kemudian memuat naiknya secara automatik ke **Google Drive** melalui giliran resumable 8 MiB yang tahan gangguan.

---

## Kandungan

1. [Keperluan Sistem](#1-keperluan-sistem)
2. [Struktur Projek & Seni Bina](#2-struktur-projek--seni-bina)
3. [Persediaan Google Cloud & OAuth 2.0](#3-persediaan-google-cloud--oauth-20)
4. [Persediaan Xcode, Bundle ID & Signing](#4-persediaan-xcode-bundle-id--signing)
5. [Tetapan Kamera Sony α6400](#5-tetapan-kamera-sony-%CE%B16400)
6. [Storan Fail & Giliran Muat Naik](#6-storan-fail--giliran-muat-naik)
7. [Had Yang Diketahui](#7-had-yang-diketahui)
8. [Masalah Biasa & Penyelesaian](#8-masalah-biasa--penyelesaian)

---

## 1. Keperluan Sistem

- **Xcode:** 16.0 atau lebih baharu (Swift 5)
- **Peranti Sasaran:** iOS 17.0+ / iPadOS 17.0+ (`TARGETED_DEVICE_FAMILY = 1,2`)
  - Untuk sambungan kabel USB terus ke kamera Sony α6400: **iPhone 15 / 16+ (port USB-C)** atau **iPad dengan port USB-C**, menggunakan kabel **Micro-USB (Multi) ke USB-C** yang menyokong data.
- **Pustaka Luar:** Tiada (100% rangka kerja rasmi Apple: `SwiftUI`, `Combine`, `ImageCaptureCore`, `AVFoundation`, `AuthenticationServices`, `CryptoKit`, `Security`, `ImageIO`).

---

## 2. Struktur Projek & Seni Bina

Semua keadaan UI diurus pada `@MainActor` melalui satu `AppModel` yang memegang `AppSettings`, `GoogleAuth`, `DriveClient`, `UploadQueue` dan `SonyCameraManager` sebagai `EnvironmentObject`:

```text
AutoJer/
├── AutoJer.xcodeproj/
├── README.md
└── AutoJer/
    ├── App/
    │   ├── AutoJerApp.swift        # Titik masuk @main & kunci orientasi iPhone/iPad
    │   ├── RootView.swift          # Penghala aliran utama (Welcome -> Choose -> Sony/Phone)
    │   ├── AppModel.swift          # Pemegang servis utama & kawalan isIdleTimerDisabled
    │   ├── AppSettings.swift       # Tetapan UserDefaults & dwibahasa tr() / L.t()
    │   ├── Config.swift            # GOOGLE_CLIENT_ID, skema redirect & pemalar ketul 8 MiB
    │   └── FileStore.swift         # Pengurusan Documents/AutoJer/<yyyy-MM-dd>/ & queue.json
    ├── Design/
    │   ├── Theme.swift             # Token warna, fon Space Grotesk Bold / sistem & haptik
    │   ├── DeviceLayout.swift      # Pembantu responsif iPhone, iPad & Split View
    │   ├── LogoMark.swift          # Bentuk vektor logo kamera + anak panah muat naik
    │   ├── Components.swift        # Butang pil utama, kad, kawalan bersegmen, suis & cip
    │   └── GlassTabBar.swift       # Bar tab kaca terapung 68 pt (ultraThinMaterial)
    ├── Features/
    │   ├── Welcome/                # Animasi alu-aluan tepat 3.0 saat (skala x1.35 pada iPad)
    │   ├── Choose/                 # Pilihan kamera Sony atau peranti + "Ingat pilihan saya"
    │   ├── Sony/                   # Bar sisi 264 pt iPad, skrin Sambung USB-C / Wi-Fi
    │   ├── Session/                # Sesi langsung, statistik Drive, penapis & grid foto
    │   ├── Settings/               # Tetapan dwibahasa BM/EN, folder Drive & akaun Google
    │   └── PhoneCamera/            # Kamera AVFoundation, RotationCoordinator & rel iPad
    ├── Services/
    │   ├── Drive/                  # OAuth 2.0 PKCE (S256), Keychain & muat naik resumable
    │   ├── Sony/                   # ICDeviceBrowser, jabat tangan PTP Sony & Mass Storage
    │   └── Upload/                 # UploadQueue (3 serentak, auto-retry) & ThumbnailStore
    └── Assets.xcassets/            # AccentColor (#FFB224) & AppIcon 1024x1024
```

---

## 3. Persediaan Google Cloud & OAuth 2.0

AutoJer menggunakan OAuth 2.0 + PKCE (`S256`) terus melalui `ASWebAuthenticationSession` dengan skop minimum `drive.file` (hanya mengakses fail dan folder yang dicipta oleh AutoJer sahaja).

1. Buka [Google Cloud Console](https://console.cloud.google.com/) dan cipta projek baharu (contoh: `AutoJer Studio`).
2. **Hidupkan Google Drive API:**
   - Pergi ke **APIs & Services → Library**.
   - Cari **Google Drive API** dan klik **Enable**. *(Jika langkah ini dilangkau, AutoJer akan memaparkan ralat `"Google Drive API belum dihidupkan"`).*
3. **Konfigurasi OAuth Consent Screen (atau Google Auth Platform):**
   - Pergi ke **APIs & Services → OAuth consent screen** *(dalam paparan baharu Google Cloud, ia mungkin dinamakan **Google Auth Platform → Overview / Branding / Audience**)*.
   - Jika diminta klik **Get started**, isi:
     - **App name:** `AutoJer`
     - **User support email:** pilih emel Gmail anda
     - **Audience:** pilih **External**
     - **Contact Information:** masukkan emel anda → tandakan persetujuan → klik **Create**.
   - Pada bahagian **Data Access / Scopes**, klik **Add or remove scopes** dan pastikan tiga skop ini ditambah:
     - `openid`
     - `email`
     - `https://www.googleapis.com/auth/drive.file`
   - Pada bahagian **Audience → Test users**, klik **+ Add users** dan masukkan alamat Gmail yang anda akan gunakan untuk log masuk di dalam AutoJer *(wajib selagi aplikasi berstatus Testing, jika tidak Google akan memaparkan `Error 403: access_denied`)*.
4. **Cipta Kredensial OAuth iOS:**
   - Pergi ke **APIs & Services → Credentials** → klik **+ CREATE CREDENTIALS** di bahagian atas → pilih **OAuth client ID** *(atau dalam Google Auth Platform: **Clients → + Create Client**)*.
   - Isi borang mengikut panduan ini:
     - **Application type:** Pilih **iOS**
     - **Name:** `AutoJer iOS` *(nama rujukan dalam konsol sahaja)*
     - **Bundle ID:** Masukkan satu ID unik berformat terbalik (huruf kecil tanpa ruang), contohnya `com.autojer.studioanda` *(catatkan ID ini kerana ia mesti sama dengan `PRODUCT_BUNDLE_IDENTIFIER` dalam Xcode)*.
     - **App Store ID:** **Biarkan kosong** *(pilihan / tidak diperlukan)*.
     - **Team ID:** **Biarkan kosong** *(pilihan / tidak diperlukan, walaupun anda guna Apple ID percuma)*.
   - Klik **Create**. Satu tetingkap pop-up akan memaparkan **Client ID** (contoh: `123456789012-abcdefg.apps.googleusercontent.com`). Klik ikon **Copy** untuk menyalinnya.
5. **Masukkan Client ID ke dalam `Config.swift`:**
   - Buka `AutoJer/App/Config.swift` dan gantikan `[GOOGLE_CLIENT_ID]`:
     ```swift
     static let googleClientID = "123456789012-abcdefg.apps.googleusercontent.com"
     ```
   - AutoJer akan menjana skema redirect terbalik (`com.googleusercontent.apps.123456789012-abcdefg:/oauth2redirect`) secara automatik.

---

## 4. Persediaan Xcode, Bundle ID & Signing

1. Buka `AutoJer.xcodeproj` dalam **Xcode 16+**.
2. Klik projek **AutoJer** pada bar navigasi kiri → pilih sasaran **AutoJer** → buka tab **Signing & Capabilities**.
3. Tandakan **Automatically manage signing** dan pilih **Team** Apple ID anda.
4. Tukar **Bundle Identifier** (`com.autojer.app` / `[BUNDLE_ID]`) kepada ID unik milik anda sendiri, contohnya:
   ```text
   com.namastudio.autojer
   ```
   *(Pastikan Bundle ID ini sama dengan yang didaftarkan dalam Google Cloud Console).*
5. **Nota Akaun Apple ID Percuma (Personal Team):**
   - Aplikasi yang dipasang menggunakan Apple ID percuma akan **tamat tempoh selepas 7 hari** dan perlu dipasang semula melalui Xcode.
   - Bundle ID mesti unik di seluruh ekosistem Apple.
   - Pada peranti fizikal iPhone/iPad buat kali pertama, buka **Tetapan iOS → Umum (General) → VPN & Pengurusan Peranti (Device Management)** dan ketik **Trust** pada sijil pembangun anda.

---

## 5. Tetapan Kamera Sony α6400

Gunakan kabel **Micro-USB (Multi) ke USB-C** yang menyokong pemindahan data (bukan kabel pengecas sahaja).

### A. Mod Tangkapan Langsung — `PC Remote` (Utama untuk Foto)
1. Pada kamera Sony α6400, tekan **MENU**.
2. Pergi ke tab **Persediaan / Setup** (ikon beg alatan).
3. Pilih **[USB Connection] → [PC Remote]**.
4. Pilih **[USB LUN Setting] → [Single]** (disyorkan supaya sambungan lebih pantas).
5. Pilih **[Still Img. Save Dest.] → [PC+Camera]** *(sangat penting supaya salinan asal turut tersimpan di kad SD kamera)*.
6. Sambung kabel USB-C ke iPhone/iPad dan hidupkan kamera. Setiap kali butang rana kamera ditekan, gambar akan dipindahkan terus ke AutoJer.

### B. Mod Kad SD & Video — `Mass Storage` (Sandaran & Import Video MP4)
- Mod `PC Remote` Sony tidak menghantar fail video melalui PTP.
- Untuk mengimport **video MP4/MTS** atau menyalin semua foto yang ditangkap **pada hari ini** dari kad SD:
  1. Pada kamera, buka **MENU → Persediaan → [USB Connection] → [Mass Storage]**.
  2. Sambung kamera ke iPhone/iPad.
  3. AutoJer akan mengimbas fail bertarikh hari ini secara automatik, mengelak pendua (sehingga 5,000 rekod `nama|saiz|tarikh`), menyalin ke storan setempat dan memasukkannya ke giliran Google Drive.

---

## 6. Storan Fail & Giliran Muat Naik

- **Salinan Setempat (`Files` App):**
  Semua fail disimpan dahulu di `Documents/AutoJer/<yyyy-MM-dd>/`. Kerana `UIFileSharingEnabled` dan `LSSupportsOpeningDocumentsInPlace` diaktifkan, anda boleh membuka aplikasi **Files** pada iPhone/iPad → **On My iPhone/iPad → AutoJer** untuk melihat atau berkongsi semua fail asal pada bila-bila masa.
- **Ketahanan Giliran:**
  Status giliran dan URL sesi muat naik resumable disimpan dalam `Application Support/AutoJer/queue.json`. Jika internet terputus (contohnya mod pesawat) atau app ditutup semasa memuat naik video besar, ketul 8 MiB akan menyambung semula dari ofset terakhir (`HTTP 308 Range`) tanpa memuat naik semula dari awal.
- **Lakaran:**
  Lakaran 360 px untuk JPEG, HEIF, Sony ARW dan video dijana secara setempat di `Caches/Thumbnails/`.

---

## 7. Had Yang Diketahui

1. **PC Remote pada iOS (`ImageCaptureCore`):** Arahan PTP tersuai Sony (`0x9201` / `0x9202` / `0xC201` / `0xFFFFC001`) dibina mengikut spesifikasi awam libgphoto2, namun tingkah laku `ImageCaptureCore` pada iOS boleh berbeza mengikut versi iOS dan penyesuai USB-C. Jika jabat tangan `PC Remote` tidak berjaya, AutoJer akan beralih secara automatik kepada mod **Mass Storage** sebagai sandaran yang kukuh.
2. **Wi-Fi Sony ("Send to Computer"):** Belum dibina dalam versi ini (dipaparkan sebagai *"Akan datang"* dalam UI).
3. **Masa Muat Naik Latar iOS:** iOS hanya memberikan masa latar singkat (`beginBackgroundTask`) selepas aplikasi ditutup atau diminimumkan. Untuk pemindahan acara yang besar, kekalkan AutoJer terbuka di skrin (AutoJer mengekalkan skrin hidup secara automatik sepanjang aliran Sony dan semasa merakam video).
4. **Simulator Xcode:** Simulator tidak mempunyai perkakasan kamera fizikal atau port USB kamera. Gunakan Simulator untuk menguji aliran UI, dwibahasa BM/EN dan susun atur Split View iPad; uji tangkapan kamera dan sambungan USB Sony pada peranti iPhone/iPad sebenar.

---

## 8. Masalah Biasa & Penyelesaian

| Masalah / Mesej Ralat | Punca | Penyelesaian |
| :--- | :--- | :--- |
| **"Log masuk semula dan tandakan kotak Google Drive"** | Kotak kebenaran Google Drive tidak ditandakan semasa skrin log masuk OAuth Google. | Ketik **Log masuk Google** semula dan pastikan kotak kebenaran Google Drive ditandakan sebelum menekan *Continue*. |
| **"Google Drive API belum dihidupkan"** | Projek Google Cloud belum mengaktifkan servis Google Drive API. | Buka Google Cloud Console → **APIs & Services → Library → Google Drive API → Enable**, tunggu 1–2 minit dan ketik **Cuba semula**. |
| **"Client ID Google belum ditetapkan dalam Config.swift"** | Pemegang tempat `[GOOGLE_CLIENT_ID]` belum diganti. | Masukkan Client ID OAuth iOS sebenar anda di dalam `AutoJer/App/Config.swift`. |
| **Kamera Sony kekal "Mencari kamera…"** | Kabel hanya menyokong pengecasan, kamera dalam mod tidur, atau penyesuai tidak cukup kuasa. | Gunakan kabel data Micro-USB ke USB-C yang berkualiti, pastikan bateri kamera mencukupi, matikan *Power Save Start Time* yang terlalu singkat pada kamera, atau cuba mod **Mass Storage**. |
| **Video Sony tidak muncul semasa menangkap** | Kamera berada dalam mod `PC Remote` (yang hanya menghantar foto pegun). | Tukar kamera kepada **MENU → Persediaan → [USB Connection] → [Mass Storage]** dan pastikan suis **Import video (MP4)** dihidupkan dalam Tetapan AutoJer. |
| **Muat naik menunggu walaupun ada rangkaian 4G/5G** | Suis **Guna data selular** dimatikan secara lalai untuk menjimatkan kuota. | Buka **Tetapan** dalam AutoJer dan hidupkan **Guna data selular**, atau sambung ke rangkaian Wi-Fi. |
