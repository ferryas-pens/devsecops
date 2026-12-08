# LAPORAN PRAKTIKUM WORKSHOP DEVOPS
## Bab 6 (Studi Kasus PMB) — Centralized Logging, Investigasi Insiden, dan Resiliensi Pipeline dengan Fluent Bit dan PostgreSQL

**Disusun untuk Memenuhi Tugas Mata Kuliah:**  
Workshop DevOps & DevSecOps

**Disusun Oleh:**  
- **Nama:** Dafa Ahmad Fahrisi  
- **NRP:** 3126640010  
- **Program Studi:** D4 Lanjut Jenjang Teknik Informatika  
- **Institusi:** Politeknik Elektronika Negeri Surabaya  
- **Tahun:** 2026  

---

## 1. RINGKASAN EKSEKUTIF & TUJUAN PRAKTIKUM

Portal Penerimaan Mahasiswa Baru (**PMB DevSecOps Lab**) menerima keluhan operasional bahwa transaksi pendaftaran berhenti pada status `PROCESSING` dan tidak kunjung selesai, sementara seluruh container Docker berada pada status `Up`. Kondisi ini membuktikan bahwa status kesehatan container di level proses (`PID 1`) tidak otomatis mencerminkan kesehatan fungsi bisnis aplikasi.

Praktikum Studi Kasus PMB Bab 6 bertujuan untuk:
1. Membedakan peran database transaksi (`app-db`) dan backend *centralized logging* (`log-db`).
2. Menghasilkan *structured log* dalam format JSON tanpa membocorkan data pribadi (*PII*) maupun kredensial (*secret*).
3. Mengorelasikan event lintas layanan (*cross-service tracing*) menggunakan pengenal unik `X-Request-ID` (`REQ-<hex32>`).
4. Merekonstruksi kronologi insiden secara forensik menggunakan kueri SQL pada tipe data `JSONB` di `log-db`.
5. Menguji mekanisme *retry*, *timeout*, *filesystem buffering*, pemulihan (*recovery*), serta risiko duplikasi/kehilangan log pada kondisi kegagalan backend.
6. Mengumpulkan *auditable evidence* tanpa menyertakan berkas rahasia (`.env`).

---

## 2. ARSITEKTUR SISTEM PMB & PIPELINE CENTRALIZED LOGGING

Sistem laboratorium mengimplementasikan alur pendaftaran mahasiswa baru yang terdiri atas enam layanan utama yang terisolasi dalam jaringan Docker Bridge (`app-net` dan `logging-net`):

| **Kontainer / Service** | **Image / Stack** | **Akses Host** | **Fungsi dan Tanggung Jawab** |
| :--- | :--- | :--- | :--- |
| `registration-api` | Flask 3.1.3 / Gunicorn | `127.0.0.1:8080` | Antarmuka web portal, manajemen sesi pengguna, proteksi CSRF, validasi input, dan propagasi header `X-Request-ID`. |
| `auth-service` | Flask 3.1.3 / Gunicorn | Internal (Terisolasi) | Layanan autentikasi internal menggunakan hashing `PBKDF2-HMAC-SHA256`. Mencatat event audit login tanpa membocorkan password. |
| `verification-worker` | Python Worker | Internal (Terisolasi) | Pemroses verifikasi berkas pendaftaran secara asinkron (*polling* status `SUBMITTED`) dengan *controllable failure switch* untuk simulasi insiden timeout. |
| `app-db` | `postgres:16-alpine` | Internal (Terisolasi) | PostgreSQL 16 khusus data transaksi pendaftaran (`registrations`) dan tabel kontrol laboratorium (`lab_control`). |
| `fluent-bit` | `fluent/fluent-bit:4.2.8` | `127.0.0.1:2020`, `127.0.0.1:24224` | *Log collector* via Docker Fluentd logging driver, *filesystem buffering* (`/var/log/flb-storage`, batas 256 MB), dan routing log ke `log-db`. |
| `log-db` | `postgres:16-alpine` | Internal (Terisolasi) | PostgreSQL 16 khusus analitik log terpusat (`logs.fluentbit`) yang menyimpan `tag`, `time`, dan `data JSONB` dengan indeks GIN. |

![Arsitektur Sistem PMB dan Pipeline Centralized Logging](../assets/gambar-pmb-arsitektur.jpg)
*Gambar 6PMB.1: Arsitektur enam layanan PMB yang memisahkan zona aplikasi (`app-net`) dan pipeline log terpusat (`logging-net`) menggunakan Docker Fluentd logging driver dan Fluent Bit.*

![Arsitektur Integrasi Runtime dan Observability Logging](../assets/gambar-19.png)
*Gambar 6PMB.2: Konteks arsitektur DevSecOps menyeluruh antara **Runtime plane** (layanan web/API dan PostgreSQL) dan **Observability plane** (`Fluent Bit` -> `Log store PostgreSQL`).*

### 2.1 Keamanan Log: Redaction dan Perlindungan Privasi
Log yang tidak disaring berpotensi membocorkan kredensial atau melanggar regulasi privasi data (seperti UU Perlindungan Data Pribadi). Pada laboratorium ini:
1. **Redaction Otomatis:** Fungsi `redact()` menyaring kata kunci sensitif (`password`, `authorization`, `cookie`, `session`, `bearer`, `secret`, `token`) menjadi `[REDACTED]`.
2. **Minimasi Data (PII):** Informasi pribadi mahasiswa seperti nama lengkap dan alamat email tidak dimasukkan ke dalam payload *structured log*; log hanya mencatat pengenal pseudonim `user_ref` dan `registration_id`.
3. **Validasi `X-Request-ID`:** Header `X-Request-ID` dari client divalidasi dengan pola regex `^REQ-[a-f0-9]{32}$`. Jika tidak sesuai, ID dari client dibuang dan diganti dengan ID baru buatan server untuk mencegah *log injection/forgery*.

---

## 3. LANGKAH PRAKTIKUM, HASIL PENGUJIAN & REKONSTRUKSI INSIDEN

### 3.1 Penyiapan Lingkungan dan Status Layanan
Inisialisasi lingkungan dijalankan menggunakan `./scripts/setup.sh` (membuat `.env` dengan kredensial acak dan *session secret* unik) dan `./scripts/validate.sh` (memvalidasi sintaks Compose, skrip shell, serta unit test modul `common.py`). Seluruh stack dijalankan dengan `docker compose up -d --build`.

Status layanan yang tercatat pada `reports/compose-ps.txt`:

```text
NAME                            IMAGE                         COMMAND                  SERVICE               CREATED        STATUS                    PORTS
pmb-lab-app-db-1                postgres:16-alpine            "docker-entrypoint.s…"   app-db                12 hours ago   Up 32 seconds (healthy)   5432/tcp
pmb-lab-auth-service-1          pmb-lab-auth-service          "gunicorn --bind 0.0…"   auth-service          12 hours ago   Up 32 seconds (healthy)   8080-8081/tcp
pmb-lab-fluent-bit-1            fluent/fluent-bit:4.2.8       "/fluent-bit/bin/flu…"   fluent-bit            12 hours ago   Up 30 seconds             127.0.0.1:2020->2020/tcp, 127.0.0.1:24224->24224/tcp
pmb-lab-log-db-1                postgres:16-alpine            "docker-entrypoint.s…"   log-db                12 hours ago   Up 32 seconds (healthy)   5432/tcp
pmb-lab-registration-api-1      pmb-lab-registration-api      "gunicorn --bind 0.0…"   registration-api      12 hours ago   Up 32 seconds (healthy)   127.0.0.1:8080->8080/tcp, 8081/tcp
pmb-lab-verification-worker-1   pmb-lab-verification-worker   "python worker.py"       verification-worker   12 hours ago   Up 32 seconds             8080-8081/tcp
```

![Alur Investigasi Insiden dan Ketahanan Buffering Pipeline Log PMB](../assets/gambar-pmb-investigasi.jpg)
*Gambar 6PMB.3: Alur rekonstruksi insiden mode `timeout` menggunakan `X-Request-ID` serta pengujian resiliensi buffering disk Fluent Bit saat `log-db` dihentikan.*

### 3.2 Tahap A — Baseline (Operasi Normal)
- **Mode Kontrol Insiden:** `none`
- **Request ID:** `REQ-605e319b7ba846dd9d29974305cd5632`
- **Public ID Registrasi:** `358d6dc2-31da-4457-9be7-4305e13efbb7`
- **Status Akhir (`app-db`):** `VERIFIED` (`attempt = 1`, `failure_code = NULL`, selesai dalam ~2 detik pada `2026-10-28 03:50:34`).

Pada kondisi normal (`./scripts/demo-normal.sh`), `registration-api` menerbitkan event `registration_submitted`, kemudian `verification-worker` mengambil antrean dan menyelesaikan verifikasi (`verification_completed`) pada percobaan pertama tanpa retry.

### 3.3 Tahap B — Failure Injection (Simulasi Insiden Timeout)
- **Mode Kontrol Insiden:** `timeout` (`./scripts/set-incident.sh timeout` / `./scripts/demo-incident.sh`)
- **Request ID:** `REQ-f6ac79fb7f284e48b1a4a7db1ab25715`
- **Public ID Registrasi:** `70012d12-f96c-4384-954c-14595c39e3f5`
- **Status Akhir (`app-db`):** `FAILED` (`attempt = 3`, `failure_code = VERIFY-TIMEOUT`)

Berdasarkan agregasi pada `logs.fluentbit` (`reports/incident-analysis.txt`), **service pertama dan satu-satunya** yang memicu peringatan dan kesalahan adalah **`verification-worker`** (3 event `WARN` dan 1 event `ERROR`).

**Kronologi Rekonstruksi dari `log-db`:**

| **No** | **Waktu (UTC)** | **Service** | **Event Name** | **Severity** | **Attempt** | **Error Code** | **Keterangan** |
| :---: | :--- | :--- | :--- | :---: | :---: | :--- | :--- |
| 1 | `2026-10-28 03:52:14` | `registration-api` | `registration_submitted` | `INFO` | `-` | `-` | Formulir diterima dan disimpan ke `app-db`. |
| 2 | `2026-10-28 03:52:14` | `registration-api` | `http_request` | `INFO` | `-` | `-` | Respons HTTP dicatat dengan `request_id` yang sama. |
| 3 | `2026-10-28 03:52:15` | `verification-worker` | `verification_retry` | `WARN` | `1` | `-` | Koneksi dependensi timeout; percobaan ulang ke-1. |
| 4 | `2026-10-28 03:52:16` | `verification-worker` | `verification_retry` | `WARN` | `2` | `-` | Koneksi masih timeout; percobaan ulang ke-2. |
| 5 | `2026-10-28 03:52:17` | `verification-worker` | `verification_retry` | `WARN` | `3` | `-` | Koneksi masih timeout; batas maksimal retry ke-3. |
| 6 | `2026-10-28 03:52:18` | `verification-worker` | `dependency_timeout` | `ERROR` | `3` | `VERIFY-TIMEOUT` | Worker menandai transaksi `FAILED` dan menghentikan retry. |

### 3.4 Tahap C — Recovery (Pemulihan Transaksi)
- **Langkah Pemulihan:** Mode insiden dikembalikan ke `none` melalui `./scripts/set-incident.sh none`.
- **Transaksi Baru:** `REQ-72bb18c6ba45424fb47c9fcdfc588b38` (`public_id`: `f107084a-80e2-4ca9-80d3-8ad627d05dd6`) berhasil diproses menjadi **`VERIFIED`** (`attempt = 1`) pada `2026-10-28 03:53:11`.
- **Mengapa transaksi lama (`FAILED`) tidak otomatis berubah?** Status `FAILED` merupakan *terminal state*. Worker hanya melakukan *polling* pada baris berstatus `SUBMITTED` agar tidak terjebak memproses ulang record gagal secara terus-menerus (*resource exhaustion*).

### 3.5 Tahap D — Resilience Logging (Buffering & Recovery `log-db`)
- **Langkah Pengujian (`./scripts/demo-resilience.sh`):**
  1. Layanan `log-db` dihentikan sementara (`docker compose stop log-db`).
  2. Transaksi baru dikirimkan saat `log-db` mati: `REQ-58bfe141b20f481cb65634d5e860035e` (`public_id`: `2bd2914e-9240-4d38-afb4-94aa85f3177f`).
- **Hasil Pengamatan:**
  - Aplikasi tetap memproses pendaftaran hingga status **`VERIFIED`** di `app-db`, membuktikan *decoupling* antara transaksi bisnis dan logging backend.
  - Fluent Bit menahan chunk log pada buffer filesystem (`/var/log/flb-storage`) dan mencatat peringatan retry pada log internalnya.
  - Setelah `log-db` dijalankan kembali (`docker compose start log-db`), Fluent Bit secara otomatis melakukan *flush* backlog sehingga event `REQ-58bfe141b20f481cb65634d5e860035e` tercatat di `logs.fluentbit`.

Rekap status seluruh transaksi dari `reports/registration-status.txt`:

```text
              public_id               |  status  | attempt |  failure_code  |              request_id              |          updated_at           
--------------------------------------+----------+---------+----------------+--------------------------------------+-------------------------------
 358d6dc2-31da-4457-9be7-4305e13efbb7 | VERIFIED |       1 |                | REQ-605e319b7ba846dd9d29974305cd5632 | 2026-10-28 03:50:34.304546+00
 70012d12-f96c-4384-954c-14595c39e3f5 | FAILED   |       3 | VERIFY-TIMEOUT | REQ-f6ac79fb7f284e48b1a4a7db1ab25715 | 2026-10-28 03:52:18.120059+00
 f107084a-80e2-4ca9-80d3-8ad627d05dd6 | VERIFIED |       1 |                | REQ-72bb18c6ba45424fb47c9fcdfc588b38 | 2026-10-28 03:53:11.754891+00
 2bd2914e-9240-4d38-afb4-94aa85f3177f | VERIFIED |       1 |                | REQ-58bfe141b20f481cb65634d5e860035e | 2026-10-28 03:54:09.010932+00
(4 rows)
```

---

## 4. JAWABAN PERTANYAAN ANALITIS

1. **Mengapa status container `Up` tidak membuktikan fungsi bisnis sehat?**  
   Status `Up` hanya menandakan proses utama (`PID 1`) di dalam container belum keluar (*exit*). Status tersebut tidak memeriksa apakah worker mengalami *deadlock*, apakah koneksi ke dependensi eksternal timeout, atau apakah transaksi bisnis berhasil diselesaikan.
2. **Apa perbedaan *event time*, waktu penerimaan collector, dan waktu penyimpanan database?**  
   *Event time* adalah waktu saat aplikasi menulis log; waktu penerimaan collector adalah waktu saat Fluent Bit menerima paket dari Docker logging driver; sedangkan waktu penyimpanan database adalah waktu commit `INSERT` di PostgreSQL `log-db`. Selisih ketiganya menunjukkan latensi pipeline atau antrean buffering.
3. **Mengapa nama dan email tidak dimasukkan ke *structured log*?**  
   Nama dan email termasuk *Personally Identifiable Information (PII)*. Prinsip *data minimization* (UU PDP/GDPR) melarang penyimpanan PII mentah di log terpusat agar tidak memperluas risiko kebocoran data pada analitik maupun backup.
4. **Apa risiko penggunaan `request_id` dari client tanpa validasi?**  
   Rentan terhadap *log injection/forgery* (penyisipan karakter newline atau JSON palsu) dan *cross-trace hijacking* (mengacaukan korelasi transaksi pengguna lain). Validasi regex `^REQ-[a-f0-9]{32}$` mencegah penyalahgunaan tersebut.
5. **Apa yang terjadi bila buffer Fluent Bit mencapai batas 256 MB (`storage.total_limit_size 256M`)?**  
   Fluent Bit mengaktifkan *backpressure* dengan menjeda input plugin. Jika buffer driver Docker juga penuh, log baru dapat dibuang (*dropped*) agar aplikasi tidak mengalami *blocking* berkepanjangan.
6. **Bagaimana mendeteksi duplikasi record setelah retry (karena semantik *at-least-once*)?**  
   Dengan mengelompokkan record berdasarkan kombinasi kunci (`request_id`, `event`, `attempt`) menggunakan `HAVING count(*) > 1`, atau menambahkan kolom `event_hash` (SHA-256) dengan konstrain `UNIQUE` pada tabel target.
7. **Kapan PostgreSQL tidak lagi sesuai sebagai backend log utama?**  
   Ketika laju ingesti mencapai puluhan ribu event per detik (overhead ACID/WAL tinggi) atau kapasitas mencapai puluhan terabyte yang membutuhkan pencarian teks penuh berkecepatan tinggi; pada skala tersebut lebih tepat menggunakan ClickHouse, Grafana Loki, atau Elasticsearch.
8. **Kontrol apa yang harus ditambahkan sebelum arsitektur serupa dipakai pada produksi?**  
   Enkripsi **mTLS** antar-komponen dan ke database, pengelolaan rahasia via **Secret Manager** (bukan `.env` teks biasa), *time-based partitioning* dan *retention policy*, *automated log masking*, serta *real-time alerting* untuk lonjakan event `ERROR`.

---

## 5. RINGKASAN BUKTI AUDIT (EVIDENCE MINIMUM)

Seluruh artefak bukti dikumpulkan otomatis melalui `./scripts/collect-evidence.sh` ke direktori `Tugas6PMB/reports/` tanpa menyertakan `.env`:

| **Berkas Bukti** | **Deskripsi Isi** |
| :--- | :--- |
| [`reports/registration-status.txt`](../Tugas6PMB/reports/registration-status.txt) | Status 4 transaksi pengujian (Baseline, Incident, Recovery, Resilience) di `app-db`. |
| [`reports/incident-analysis.txt`](../Tugas6PMB/reports/incident-analysis.txt) | Hasil query volume event per tag (`217` registration-api, `83` auth-service, `9` verification-worker), kronologi insiden, dan audit secret (`0 rows`). |
| [`reports/compose-ps.txt`](../Tugas6PMB/reports/compose-ps.txt) | Status kesehatan seluruh 6 container Docker Compose. |
| [`reports/fluent-bit-metrics.json`](../Tugas6PMB/reports/fluent-bit-metrics.json) | Metrik internal Fluent Bit (`18` record input `forward.0`, `0` error output, `0` dropped records). |
| [`reports/config-sha256.txt`](../Tugas6PMB/reports/config-sha256.txt) | Checksum SHA-256 untuk 10 berkas konfigurasi dan kode sumber (`compose.yaml`, `app/*.py`, `fluent-bit.conf`, skrip init & query). |

**Hasil Audit Secret (`reports/incident-analysis.txt`):**  
Query pemeriksaan pola sensitif `(password|passwd|authorization|bearer|cookie|session[_-]?secret|api[_-]?key)` pada `logs.fluentbit` menghasilkan **`0 rows`** — terbukti tidak ada kebocoran kredensial pada log terpusat.

---

## 6. PERNYATAAN KETERBATASAN PENGUJIAN & KESIMPULAN

### 6.1 Keterbatasan Pengujian
1. Pengujian dilakukan pada lingkungan lokal terisolasi (Docker Compose dengan HTTP `localhost`), bukan klaster produksi multi-node dengan TLS/mTLS.
2. Injeksi kegagalan menggunakan *controllable failure switch* (`lab_control.incident_mode = 'timeout'`) yang bersifat deterministik, bukan *chaos testing* jaringan fisik.
3. Seluruh akun dan data pendaftaran (`student`) bersifat sintetis dan tidak memuat data pribadi nyata.

### 6.2 Kesimpulan
Implementasi *centralized logging* berbasis **Fluent Bit** dan **PostgreSQL (`JSONB`)** pada studi kasus PMB berhasil membuktikan korelasi lintas layanan melalui `X-Request-ID`, merekonstruksi akar masalah `VERIFY-TIMEOUT` pada `verification-worker`, serta mempertahankan kelangsungan transaksi bisnis meskipun backend log sempat dihentikan (*filesystem buffering*). Seluruh kontrol privasi (*redaction* dan penghilangan PII) terverifikasi berjalan dengan **0 temuan kebocoran secret**.
