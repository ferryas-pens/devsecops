## BAB 06 – STUDI KASUS PMB

### Arsitektur Sistem PMB

Sistem laboratorium ini mengimplementasikan alur pendaftaran mahasiswa baru (PMB) yang terdiri atas enam layanan utama yang saling terhubung melalui jaringan Docker Bridge internal:

| **Kontainer** | **Kategori** | **Akses Host** | **Fungsi dan Tanggung Jawab** |
| --- | --- | --- | --- |
| registration-api | Web Portal & API | 127.0.0.1:8080 | Antarmuka web Flask/Gunicorn, manajemen sesi pengguna, CSRF protection, dan penyematan header X-Request-ID. |
| auth-service | Authentication Service | Internal (Terisolasi) | Layanan autentikasi internal menggunakan hashing PBKDF2-HMAC-SHA256. Menghasilkan event audit login tanpa membocorkan password. |
| verification-worker | Background Worker | Internal (Terisolasi) | Pemroses verifikasi berkas pendaftaran secara asinkron. Memiliki controllable failure switch untuk simulasi insiden timeout. |
| app-db | Transactional DB | Internal (Terisolasi) | PostgreSQL 16 khusus data transaksi pendaftaran (registrations) dan tabel kontrol laboratorium (lab\_control). |
| fluent-bit | Log Collector & Router | 127.0.0.1:2020, :24224 | Mengumpulkan log via Docker Fluentd logging driver, menampung buffer di disk lokal, dan merutekan log ke log-db. |
| log-db | Centralized Log Storage | Internal (Terisolasi) | PostgreSQL 16 khusus analitik log terpusat. Menyimpan data tag, time, dan data JSONB dengan indeks GIN. |

![Arsitektur Integrasi Runtime dan Observability Logging](../assets/gambar-19.png)
*Gambar 6PMB.1: Konteks arsitektur terintegrasi antara **Runtime plane** (layanan web/API dan PostgreSQL) dan **Observability plane** (`Fluent Bit` -> `Log store PostgreSQL`), sejalan dengan alur pengumpulan log dari layanan PMB ke `log-db`.*

### Keamanan Log: Redaction dan Perlindungan Privasi

Log yang tidak disaring berpotensi membocorkan rahasia penting perusahaan atau melanggar regulasi privasi data (seperti UU Perlindungan Data Pribadi). Pada laboratorium ini, fungsi redact() diimplementasikan untuk menyaring kata kunci sensitif (password, authorization, cookie, session, bearer, secret, token) menjadi [REDACTED]. Selain itu, informasi pribadi mahasiswa seperti nama lengkap dan alamat email tidak dimasukkan ke dalam payload event structured log; log hanya menyimpan pengenal pseudonim user\_ref dan registration\_id.

### Praktikum dan Uji Coba

* Jalankan skrip untuk uji kesiapan environment

Inisialisasi dilakukan menggunakan skrip ./scripts/setup.sh yang secara otomatis membuat berkas .env dengan kredensial database acak dan session secret unik. Selanjutnya, berkas ./scripts/validate.sh dijalankan untuk memvalidasi sintaks Compose, skrip shell, serta unit test modul redaction.

<img src="images/image_052.png" width="780" height="297" alt="">

* Jalankan container

<img src="images/image_053.png" width="757" height="194" alt="">

* Jalankan docker compose ps

<img src="images/image_054.png" width="780" height="257" alt="">

* Tes service yang berjalan menggunakan endpoint

<img src="images/image_055.png" width="753" height="261" alt="">

* Akses endpoint <http://127.0.0.1:8080/login>

<img src="images/image_056.png" width="730" height="616" alt="">

* Daftarkan Mahasigma dengan menggunakan skrip ./scripts/demo-normal.sh

<img src="images/image_057.png" width="745" height="302" alt="test skrip normal.png">

* Menjalankan skenario insiden

<img src="images/image_058.png" width="741" height="251" alt="">

* Setelah itu lakukan simulasi via browser dengan menambahkan data peserta didik baru

<img src="images/image_059.png" width="780" height="401" alt="">

* Kemudian lakukan verifikasi

<img src="images/image_060.png" width="780" height="333" alt="">

* Matikan mode insiden

<img src="images/image_061.png" width="738" height="157" alt="">

* Melakukan penelusuran requeest id

<img src="images/image_062.png" width="780" height="262" alt="">

<img src="images/image_063.png" width="780" height="504" alt="">

<img src="images/image_064.png" width="776" height="464" alt="">

| **No** | **Service** | **Event Name** | **Severity** | **Attempt** | **Error Code** | **Uraian Kronologis Kejadian** |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | registration-api | registration\_submitted | INFO | - | - | Formulir diterima dan disimpan ke database pendaftaran. |
| 2 | verification-worker | verification\_started | INFO | - | - | Worker mengambil antrean transaksi dan memulai verifikasi. |
| 3 | verification-worker | verification\_retry | WARN | 1 | - | Koneksi ke document-verifier timeout. Percobaan ulang ke-1. |
| 4 | verification-worker | verification\_retry | WARN | 2 | - | Koneksi masih timeout. Percobaan ulang ke-2. |
| 5 | verification-worker | verification\_retry | WARN | 3 | - | Koneksi masih timeout. Percobaan ulang ke-3 (batas maksimal). |
| 6 | verification-worker | dependency\_timeout | ERROR | 3 | VERIFY-TIMEOUT | Worker menandai transaksi FAILED dan menghentikan retry loop. |

* Uji test buffering dan resilensi

<img src="images/image_065.png" width="753" height="433" alt=""><img src="images/image_066.png" width="748" height="206" alt="">

* Menjalankan verify.sh

<img src="images/image_067.png" width="744" height="368" alt="">

* Test Redaction

<img src="images/image_068.png" width="746" height="251" alt="">

* Tes Evidence

<img src="images/image_069.png" width="757" height="85" alt="">
