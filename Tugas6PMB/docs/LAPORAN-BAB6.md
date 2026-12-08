# LAPORAN PRAKTIKUM DEVSECOPS — BAB 6
## Centralized Logging dengan Fluent Bit dan PostgreSQL

---

### Informasi Praktikum
- **Topik:** Investigasi Insiden dan Resiliensi Pipeline Centralized Logging
- **Aplikasi Laboratorium:** Portal Penerimaan Mahasiswa Baru (PMB) DevSecOps Lab
- **Komponen Utama:**
  - `registration-api` (Flask 3.1.3, Gunicorn 26.2.0)
  - `auth-service` (Flask 3.1.3, Gunicorn 26.2.0)
  - `verification-worker` (Python Worker Service)
  - `app-db` (PostgreSQL 16)
  - `fluent-bit` (Fluent Bit 4.2.8 - Forward Input & PgSQL Output Plugin)
  - `log-db` (PostgreSQL 16 - Skema Log JSONB)
- **Status Lab:** Terverifikasi Penuh (*All tests passed, all services healthy, zero secrets leaked*)

---

## 1. Ringkasan Eksekutif

Portal PMB menerima keluhan operasional bahwa transaksi pendaftaran berhenti pada status `PROCESSING` dan tidak kunjung selesai. Tim operasi mendapati seluruh container Docker berada pada status `Up`. Kondisi ini membuktikan bahwa status container tidak mencerminkan kesehatan fungsi bisnis aplikasi.

Melalui investigasi forensik menggunakan **Centralized Logging** (Fluent Bit dan database analitik PostgreSQL `log-db`), sumber gangguan berhasil diidentifikasi secara presisi tanpa berasumsi pada status container. Gangguan berasal dari `verification-worker` yang mengalami timeout saat memvalidasi dependensi pada simulasi insiden. 

Seluruh siklus hidup sistem—mulai dari kondisi normal (*baseline*), injeksi kegagalan (*failure injection*), pemulihan (*recovery*), hingga pengujian ketahanan buffering saat backend log mati (*resilience logging*)—berhasil direkonstruksi dan didokumentasikan dengan bukti audit yang dapat diverifikasi (*auditable evidence*).

---

## 2. Arsitektur Pipeline & Aliran Log

```mermaid
flowchart TD
    subgraph Client & Host
        U["Browser Mahasiswa / Client"]
    end

    subgraph Application Stack [Jaringan: app-net]
        R["Registration API\n(Port 8080)"]
        A["Auth Service\n(Internal)"]
        W["Verification Worker"]
        D[("App DB\nPostgreSQL 16")]
    end

    subgraph Logging Pipeline [Jaringan: logging-net]
        F["Fluent Bit 4.2.8\n(Port 24224 / 2020)"]
        L[("Log DB\nPostgreSQL JSONB")]
    end

    U -->|"HTTP Request"| R
    R -->|"Verify Credential"| A
    R -->|"Insert / Read"| D
    W -->|"Poll & Verify"| D

    R -.->|"stdout (Docker Fluentd Driver)"| F
    A -.->|"stdout (Docker Fluentd Driver)"| F
    W -.->|"stdout (Docker Fluentd Driver)"| F

    F -->|"Storage Buffering\n(/var/log/flb-storage)"| F
    F -->|"Batch Insert\n(Output Plugin pgsql)"| L
```

### Karakteristik Desain Logging:
1. **Zero Secret Leakage:** Data kredensial, token bearer, password, dan cookie diredaksi/dikecualikan dari structured log.
2. **Korelasi Antarlayanan:** Menggunakan header `X-Request-ID` berformat `REQ-<hex32>` yang dipropagasi ke seluruh log event antarservice.
3. **Decoupled Architecture:** Database transaksi (`app-db`) dan database log (`log-db`) terpisah secara fisik dan jaringan; kegagalan pada `log-db` tidak memblokir transaksi bisnis pada `app-db`.
4. **Buffer Ketahanan:** Fluent Bit dilengkapi *filesystem buffering* (`storage.type filesystem`, batas 256MB) untuk menahan log saat database backend mengalami downtime.

---

## 3. Hasil Investigasi dan Rekonstruksi Insiden

### Tahap A — Baseline (Operasi Normal)
- **Mode Kontrol Insiden:** `none`
- **Request ID:** `REQ-605e319b7ba846dd9d29974305cd5632`
- **Public ID Registrasi:** `358d6dc2-31da-4457-9be7-4305e13efbb7`
- **Waktu Transaksi:** 03:50:32 UTC – 03:50:34 UTC (durasi penyelesaian: **~2 detik**)
- **Status Akhir di Database Transaksi (`app-db`):** `VERIFIED` (`attempt = 1`, `failure_code = NULL`)

#### Kronologi Event Log di `log-db`:
```
        time         |       service       |       event_name       | severity | attempt | status
---------------------+---------------------+------------------------+----------+---------+--------
 2026-10-28 03:50:32 | registration-api    | registration_submitted | INFO     |         | 
 2026-10-28 03:50:32 | registration-api    | http_request           | INFO     |         | 302
 2026-10-28 03:50:34 | verification-worker | verification_completed | INFO     | 1       | 
```
**Analisis:**
Pada kondisi normal, setelah formulir diserahkan, `registration-api` menerbitkan event `registration_submitted` dan merespons dengan HTTP redirect (302). Worker mengambil pendaftaran dari database dan langsung menyelesaikan verifikasi (`verification_completed`) pada attempt ke-1 tanpa jeda retry.

---

### Tahap B — Failure Injection (Simulasi Kegagalan)
- **Mode Kontrol Insiden:** `timeout`
- **Request ID:** `REQ-f6ac79fb7f284e48b1a4a7db1ab25715`
- **Public ID Registrasi:** `70012d12-f96c-4384-954c-14595c39e3f5`
- **Status Akhir di Database Transaksi:** `FAILED` (`attempt = 3`, `failure_code = VERIFY-TIMEOUT`)

#### Service Pertama yang Menghasilkan Peringatan/Kesalahan:
Berdasarkan agregasi log `logs.fluentbit`, service pertama dan satu-satunya yang memicu warning/error adalah:
**`verification-worker`** (3 event `WARN`, 1 event `ERROR`).

#### Rekonstruksi Kronologi Insiden:
```
        time         |       service       |       event_name       | severity | attempt |   error_code   
---------------------+---------------------+------------------------+----------+---------+----------------
 2026-10-28 03:52:14 | registration-api    | registration_submitted | INFO     |         | 
 2026-10-28 03:52:14 | registration-api    | http_request           | INFO     |         | 
 2026-10-28 03:52:15 | verification-worker | verification_retry     | WARN     | 1       | 
 2026-10-28 03:52:16 | verification-worker | verification_retry     | WARN     | 2       | 
 2026-10-28 03:52:17 | verification-worker | verification_retry     | WARN     | 3       | 
 2026-10-28 03:52:18 | verification-worker | dependency_timeout     | ERROR    | 3       | VERIFY-TIMEOUT
```
**Analisis Gangguan:**
1. Pendaftaran berhasil diterima oleh API pada detik `14`.
2. Worker mendeteksi dependensi eksternal mengalami timeout sehingga melakukan mekanisme retry:
   - Attempt 1 (detik `15`): `WARN` - `verification_retry`
   - Attempt 2 (detik `16`): `WARN` - `verification_retry`
   - Attempt 3 (detik `17`): `WARN` - `verification_retry`
3. Setelah mencapai batas maksimum 3 kali percobaan, worker menerbitkan event `ERROR` (`dependency_timeout`) dengan kode kesalahan `VERIFY-TIMEOUT` pada detik `18`.
4. Transaksi di database `app-db` ditandai secara permanen sebagai `FAILED`.

---

### Tahap C — Recovery (Pemulihan Transaksi)
- **Langkah Pemulihan:** Mode insiden direset kembali ke `none` melalui `scripts/set-incident.sh none`.
- **Transaksi Baru:** `REQ-72bb18c6ba45424fb47c9fcdfc588b38`
- **Status Transaksi Baru:** `VERIFIED` (`attempt = 1`).

#### Analisis Kegagalan Otomatis Transaksi Lama:
*Mengapa transaksi lama yang berstatus `FAILED` tidak otomatis berubah menjadi `VERIFIED`?*
- Status `FAILED` pada model relasional PMB adalah **terminal state** (status akhir).
- Worker hanya melakukan polling terhadap record yang berstatus `SUBMITTED`. Hal ini mencegah worker terjebak memproses ulang record rusak secara berulang yang dapat memicu degradasi performa (*resource exhaustion*).

#### Usulan Strategi Retry Terkontrol & Dead-Letter Queue (DLQ):
1. **Exponential Backoff dengan Jitter:** Menghindari beban serentak saat dependensi pulih dengan menerapkan interval retry eksponensial ($t = 2^n + \text{random}(0, 1)$).
2. **Dead-Letter Queue (DLQ):** Pendaftaran yang gagal setelah batas retry dipindahkan ke tabel/antrean khusus (`registration_dlq`).
3. **Re-drive Dashboard:** Antarmuka operator untuk memicu *manual re-drive* setelah insiden dependensi dinyatakan selesai secara operasional.

---

### Tahap D — Resilience Logging (Ketahanan Pipeline Log)
- **Langkah Pengujian:**
  1. Service `log-db` dihentikan paksa (`docker compose stop log-db`).
  2. Transaksi baru dikirimkan saat `log-db` dalam kondisi mati: `REQ-58bfe141b20f481cb65634d5e860035e`.
- **Hasil Pengamatan Aplikasi:**
  - Pendaftaran berhasil diproses tanpa gangguan di Portal PMB dan status pendaftaran di `app-db` berhasil mencapai status **`VERIFIED`**.
  - Hal ini membuktikan bahwa kegagalan backend centralized log **tidak berdampak negatif pada kelangsungan transaksi bisnis**.
- **Hasil Pengamatan Fluent Bit:**
  - Fluent Bit mendeteksi kegagalan koneksi:
    ```
    [warn] [engine] failed to flush chunk '1-1793159647.543491058.flb', retry in 10 seconds: input=forward.0 > output=pgsql.0
    [error] [output:pgsql:pgsql.0] could not translate host name "log-db" to address: Name or service not known
    ```
  - Fluent Bit menahan seluruh event ke dalam buffer filesystem (`/var/log/flb-storage`).
- **Pemulihan Backlog:**
  - Container `log-db` dijalankan kembali (`docker compose start log-db`).
  - Sesaat setelah database siap, Fluent Bit secara otomatis menguras (*flush*) antrean buffer di disk dan seluruh log event untuk `REQ-58bfe141b20f481cb65634d5e860035e` berhasil tersimpan lengkap ke tabel `logs.fluentbit`.

#### Mengapa Hasil Ini Belum Membuktikan *Exactly-Once Delivery*?
Arsitektur Fluent Bit dan Docker logging driver menjamin semantik **at-least-once delivery**, bukan *exactly-once*:
- Jika paket log telah ditulis dan di-commit ke PostgreSQL, namun koneksi jaringan terputus sebelum PostgreSQL sempat mengembalikan sinyal acknowledgement (ACK) ke Fluent Bit, maka Fluent Bit menganggap pengiriman gagal.
- Fluent Bit akan mencoba mengirim ulang (*retry*) chunk yang sama saat koneksi pulih, sehingga log yang sama akan tercatat dua kali (*duplicate records*) pada database log.

---

## 4. Jawaban Pertanyaan Analitis

### 1. Mengapa status container `Up` tidak membuktikan fungsi bisnis sehat?
Status container `Up` pada Docker Engine hanya memverifikasi bahwa *entrypoint process* (PID 1) di dalam isolasi container masih aktif dan belum mengembalikan exit code kegagalan. Status ini tidak memeriksa apakah thread worker mengalami *deadlock*, apakah koneksi pool ke database jenuh, atau apakah panggilan HTTP ke service dependensi mengalami kegagalan/timeout. Dalam insiden ini, container `verification-worker` tetap `Up`, namun seluruh verifikasi pendaftaran gagal secara fungsional.

### 2. Apa perbedaan *event time*, waktu penerimaan collector, dan waktu penyimpanan database?
- **Event Time (`timestamp` di payload JSON):** Waktu presisi ketika baris kode di aplikasi memicu pencatatan log.
- **Waktu Penerimaan Collector (`time` di Fluent Bit):** Waktu saat paket log melintasi socket Docker driver dan diterima oleh daemon Fluent Bit.
- **Waktu Penyimpanan Database (`created_at` / INSERT time):** Waktu saat instruksi SQL INSERT berhasil dikomit ke disk PostgreSQL `log-db`.
Perbedaan rentang waktu ini sangat penting dalam analisis performa untuk mengidentifikasi antrean latensi pengiriman (*pipeline lag*) atau adanya buffering saat downstream database sibuk.

### 3. Mengapa nama dan email tidak dimasukkan ke structured log?
Nama lengkap dan email adalah data pribadi teridentifikasi (Personally Identifiable Information / PII). Sesuai dengan prinsip kepatuhan regulasi privasi data (UU PDP, GDPR), structured log yang terpusat harus menerapkan minimasi data (*data minimization*). Jika PII dicatat di log, maka data tersebut akan terekspos ke semua personel yang memiliki akses pembacaan log analitis, berpotensi bocor saat pencadangan, atau melanggar hak penghapusan data pengguna (*right to be forgotten*).

### 4. Apa risiko penggunaan `request_id` dari client tanpa validasi?
Jika header `X-Request-ID` dari client dipercaya mentah-mentah tanpa validasi:
- **Log Injection / Forgery:** Penyerang dapat menyuntikkan karakter khusus (newline, format escape, atau JSON tiruan) untuk memalsukan riwayat audit log.
- **Cross-Trace Hijacking:** Penyerang dapat menggunakan ID yang bertabrakan untuk mengacaukan penelusuran insiden transaksi pengguna lain.
- **SQL / Command Injection:** Jika backend log mengeksekusi parameter query tanpa sanitasi.
Oleh karena itu, sistem memvalidasi pola regex `^REQ-[a-f0-9]{32}$`; jika tidak cocok, ID dari client dibuang dan diganti dengan ID baru buatan server.

### 5. Apa yang terjadi bila buffer Fluent Bit mencapai batas 256 MB (`storage.total_limit_size 256M`)?
Jika backend `log-db` mengalami pemadaman berkepanjangan sehingga ukuran buffer mencapai 256 MB, Fluent Bit akan mengaktifkan mekanisme *backpressure*:
- Input plugin forward akan dihentikan sementara (*paused*).
- Jika Docker driver buffer juga penuh, container aplikasi yang menulis ke `stdout` dapat mengalami blocking atau Docker daemon akan mulai membuang log baru (*drop log*) sesuai konfigurasi `fluentd-buffer-limit` dan opsi `fluentd-async: "true"` untuk menjaga agar aplikasi tidak mengalami *freeze*.

### 6. Bagaimana mendeteksi duplikasi record setelah retry?
Duplikasi dapat dideteksi menggunakan query analitik SQL yang mengelompokkan record berdasarkan kombinasi kunci identik:
```sql
SELECT 
    data ->> 'request_id' AS request_id,
    data ->> 'event' AS event_name,
    data ->> 'attempt' AS attempt,
    count(*) AS duplicate_count
FROM logs.fluentbit
WHERE tag LIKE 'pmb.%' AND left(ltrim(data ->> 'log'), 1) = '{'
GROUP BY 1, 2, 3
HAVING count(*) > 1;
```
Di samping itu, dapat ditambahkan kolom `event_hash` (misalnya SHA-256 dari timestamp dan payload) dengan konstrain *UNIQUE* di database target log.

### 7. Kapan PostgreSQL tidak lagi sesuai sebagai backend log utama?
PostgreSQL sangat ideal untuk skala awal hingga menengah dengan kemudahan query SQL dan fleksibilitas tipe data JSONB. Namun, PostgreSQL tidak lagi sesuai apabila:
- Laju penerimaan (*ingestion rate*) melampaui puluhan ribu event per detik, di mana overhead transaksi ACID dan Write-Ahead Logging (WAL) membebani I/O disk.
- Kebutuhan penyimpanan mencapai puluhan terabyte dengan indeks pencarian teks bebas yang memakan RAM besar.
- Untuk skala tersebut, arsitektur harus dialihkan ke penyimpanan khusus log berbasis *columnar* atau *inverted index* seperti ClickHouse, Grafana Loki, atau Elasticsearch.

### 8. Kontrol apa yang harus ditambahkan sebelum arsitektur serupa dipakai pada produksi?
1. **mTLS (Mutual TLS):** Komunikasi antara logging driver Docker dan Fluent Bit serta koneksi antara Fluent Bit dan database log wajib dienkripsi mTLS.
2. **Secret Management:** Kredensial database tidak boleh diletakkan di file teks `.env`, melainkan dikelola melalui secret manager terenkripsi (misal HashiCorp Vault atau AWS Secrets Manager).
3. **Partitioning & Retention Policy:** Tabel log dipartisi berbasis waktu (misal per minggu/bulan) dengan auto-dropping partisi lampau (misal > 30 hari).
4. **Log Masking & Auditing:** Sanitasi otomatis pada level collector untuk mendeteksi dan menyensor string acidental token/password.
5. **Real-time Alerting:** Integrasi alerting (misal via Prometheus / Alertmanager) bila terdeteksi lonjakan event ber-severity `ERROR` atau `WARN`.

---

## 5. Ringkasan Bukti Audit (Evidence Minimum)

Seluruh bukti eksekusi laboratorium telah dikompilasi secara otomatis ke direktori `reports/`:

| Nama Berkas Bukti | Deskripsi Isi |
|---|---|
| [`reports/registration-status.txt`](file:///c:/Users/Dafa%20Ahmad%20Fahrisi/OneDrive/Documents/Semester%207/MPP%20-%20Workshop%20DevOPS/pmb-devsecops-lab/reports/registration-status.txt) | Rekap tabel transaksi pendaftaran dari database `app-db` |
| [`reports/incident-analysis.txt`](file:///c:/Users/Dafa%20Ahmad%20Fahrisi/OneDrive/Documents/Semester%207/MPP%20-%20Workshop%20DevOPS/pmb-devsecops-lab/reports/incident-analysis.txt) | Seluruh eksekusi query SQL forensik insiden dan volume event |
| [`reports/compose-ps.txt`](file:///c:/Users/Dafa%20Ahmad%20Fahrisi/OneDrive/Documents/Semester%207/MPP%20-%20Workshop%20DevOPS/pmb-devsecops-lab/reports/compose-ps.txt) | Status kesehatan seluruh container Docker Compose |
| [`reports/fluent-bit-metrics.json`](file:///c:/Users/Dafa%20Ahmad%20Fahrisi/OneDrive/Documents/Semester%207/MPP%20-%20Workshop%20DevOPS/pmb-devsecops-lab/reports/fluent-bit-metrics.json) | Metrik runtime input, output, dan buffer collector |
| [`reports/config-sha256.txt`](file:///c:/Users/Dafa%20Ahmad%20Fahrisi/OneDrive/Documents/Semester%207/MPP%20-%20Workshop%20DevOPS/pmb-devsecops-lab/reports/config-sha256.txt) | Checksum SHA256 konfigurasi untuk validasi integritas |

### Hasil Audit Secret (Zero Leaks):
Pemeriksaan ekspresi reguler terhadap seluruh data log yang tersimpan di `logs.fluentbit`:
```sql
SELECT time, tag, left(data ->> 'log', 300) AS suspicious_message
FROM logs.fluentbit
WHERE data ->> 'log' ~* '(password|passwd|authorization|bearer|cookie|session[_-]?secret|api[_-]?key)';
```
**Hasil:** `0 rows` — Tidak ada kebocoran credential, bearer token, atau session secret pada centralized log.

---

## 6. Pernyataan Keterbatasan Pengujian

1. **Lingkungan Terisolasi:** Pengujian dijalankan pada lingkungan lokal laboratorium (WSL2 Ubuntu 26.04) menggunakan Docker Compose dan HTTP localhost.
2. **Simulasi Deterministik:** Injeksi timeout dependency dilakukan melalui tabel kontrol laboratorium (`lab_control.incident_mode`), bukan kegagalan jaringan fisik nyata (*packet drop / chaos mesh*).
3. **Data Sintetis:** Seluruh identitas, akun (`student`), dan pendaftaran menggunakan data buatan dan tidak memuat data pribadi nyata.
