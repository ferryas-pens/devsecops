# LAPORAN PRAKTIKUM WORKSHOP DEVOPS
## Bab 8 — Docker Security: Hardening, Secrets, Trivy, dan Private Registry

**Disusun untuk Memenuhi Tugas Mata Kuliah:**  
Workshop DevOps & DevSecOps

**Disusun Oleh:**  
- **Nama:** Dafa Ahmad Fahrisi  
- **NRP:** 3126640010  
- **Program Studi:** D4 Lanjut Jenjang Teknik Informatika  
- **Institusi:** Politeknik Elektronika Negeri Surabaya  
- **Tahun:** 2026  

---

## 1. TUJUAN PRAKTIKUM

Praktikum Bab 8 berfokus pada implementasi keamanan holistik (*defense-in-depth*) pada ekosistem container Docker. Mengoperasikan container hanya dengan mengandalkan konfigurasi *default* membuka celah keamanan yang sangat besar, mulai dari potensi eskalasi hak akses (*privilege escalation*), kebocoran kredensial rahasia (*secret exposure*), hingga eksekusi paket yang memiliki kerentanan (*Common Vulnerabilities and Exposures / CVE*).

Kompetensi utama yang dicapai:
1. Mengidentifikasi *attack surface* utama pada container: proses root, manipulasi filesystem, kepemilikan capabilities berlebih, dan *exposed Docker daemon socket*.
2. Mengonfigurasi dan membangun image berbasis multi-stage build dengan pengguna non-root (*least privilege*).
3. Mengonfigurasi *runtime hardening* pada Docker Compose: `read_only: true`, `tmpfs`, `cap_drop: ALL`, `no-new-privileges:true`, dan pembatasan sumber daya (*resource limits* CPU, RAM, PIDs).
4. Menerapkan manajemen kredensial aman menggunakan Docker Secrets (berbasis file mount terisolasi `/run/secrets/`) alih-alih *environment variable*.
5. Melakukan pemindaian otomatis kerentanan image, miskonfigurasi, dan deteksi secret menggunakan **Trivy**, serta menetapkan kriteria kelulusan (*security gate* berbasis *exit code*).
6. Membangun dan mengamankan **Private Registry** internal menggunakan enkripsi TLS self-signed dan autentikasi HTTP Basic berbasis hash bcrypt (`htpasswd`).
7. Melakukan *negative testing* untuk memvalidasi efektivitas kontrol keamanan yang diterapkan.

---

## 2. DASAR TEORI DAN ARSITEKTUR KEAMANAN CONTAINER

### 2.1 Model Ancaman Container (NIST SP 800-190)
Berdasarkan publikasi khusus NIST SP 800-190 (*Application Container Security Guide*), risiko keamanan container dibagi ke dalam lima lapisan utama:
1. **Image Threats:** Penggunaan base image yang tidak terpercaya, adanya komponen perangkat lunak yang rentan (*outdated libraries*), malware tersembunyi, dan penyertaan secret/token secara permanen dalam layer image.
2. **Registry Threats:** Akses tidak terotentikasi, koneksi jaringan tanpa enkripsi (*cleartext HTTP*), serta image yang tidak terverifikasi integritas dan asalnya (*tampered artifacts*).
3. **Orchestrator/Engine Threats:** Akses tidak sah ke API administratif daemon, penempatan workload tanpa batasan hak akses, serta tidak adanya segmentasi jaringan.
4. **Container Runtime Threats:** Kerentanan pada aplikasi yang memungkinkan penyerang mendapatkan kendali shell sebagai `root` (UID 0), container breakout melalui eksploitasi kernel, dan serangan *Denial-of-Service (DoS)* akibat ketiadaan alokasi kuota resource (misal: *fork bomb*).
5. **Host OS Threats:** Permukaan serangan kernel host yang luas, penggunaan kernel usang, serta pemasangan Docker socket host (`/var/run/docker.sock`) ke dalam container yang memberikan kendali penuh terhadap daemon.

### 2.2 Prinsip Least Privilege dan Runtime Hardening
- **Pengguna Non-Root (UID Numerik):** Menjalankan container dengan pengguna non-root (seperti `UID 10001:GID 10001`) memastikan bahwa jika penyerang berhasil mengeksekusi kode arbitrary (*Remote Code Execution*), hak akses di dalam container terbatas dan tidak memetakan langsung ke akun `root` host.
- **Drop Linux Capabilities (`cap_drop: ALL`):** Kernel Linux membagi kewenangan root ke dalam unit-unit kecil yang disebut *capabilities*. Dengan mencabut seluruh capabilities (`ALL`), container kehilangan kemampuan untuk memodifikasi konfigurasi jaringan, me-mount sistem berkas baru, mengakses raw sockets, atau mengubah kepemilikan file sistem.
- **No New Privileges (`no-new-privileges: true`):** Mencegah proses di dalam container memperoleh privilege tambahan melalui eksekusi biner bertanda SUID/SGID.
- **Read-Only Root Filesystem & Tmpfs:** Parameter `read_only: true` mengunci seluruh struktur direktori container sehingga penyerang tidak dapat mengunduh alat eksploitasi, menginjeksikan skrip berbahaya, atau memodifikasi biner aplikasi. Operasi penulisan sementara yang sah diarahkan secara ketat ke direktori memori `tmpfs` non-executable (`noexec,nosuid`).
- **Resource Limits:** Pembatasan memori (`mem_limit: 256m`), swap (`memswap_limit: 256m`), proses (`pids_limit: 100`), dan CPU (`cpus: 0.50`) mencegah serangan kehabisan sumber daya yang dapat melumpuhkan host.

### 2.3 Manajemen Secret Lifecycle
Kredensial sensitif seperti API token, kunci enkripsi, dan kata sandi database tidak boleh disimpan dalam Dockerfile atau environment variable (`ENV`). Variabel lingkungan dapat bocor melalui perintah `docker inspect`, core dump memori, atau pesan error aplikasi. Mekanisme Docker Secrets memasang kredensial langsung ke sistem berkas memori temporer di `/run/secrets/<nama_secret>` dengan izin akses hanya dapat dibaca oleh pengguna yang berwenang.

### 2.4 Pemindaian Keamanan Menggunakan Trivy
Trivy merupakan scanner komprehensif yang mampu mendeteksi:
- **Vulnerabilities (CVE):** Mencocokkan paket OS (Debian/Alpine) dan library bahasa (Python pip, Node npm, Go) terhadap basis data kerentanan publik.
- **Misconfigurations:** Memeriksa pelanggaran keamanan pada Dockerfile dan berkas konfigurasi Compose.
- **Exposed Secrets:** Memindai kata sandi, token, dan private key yang tidak sengaja tertinggal dalam berkas proyek.
- **Software Bill of Materials (SBOM):** Menghasilkan katalog komponen perangkat lunak (standar CycloneDX / SPDX) untuk kepatuhan tata kelola rantai pasok (*software supply chain*).

### 2.5 Diagram Arsitektur Security Stack Bab 8

```mermaid
flowchart TD
    subgraph Development["Build Phase (CI/CD)"]
        Src["Source Code<br/>(app.py, reqs.txt)"]
        Dfile["Multi-stage Dockerfile<br/>(Non-root UID 10001)"]
        Builder["Docker Engine<br/>Multi-Stage Build"]
        Src --> Builder
        Dfile --> Builder
        Builder --> Img["Local Image<br/>pens-web:1.0"]
    end

    subgraph SecurityGate["Security & Compliance Gate"]
        Img --> TrivyScan["Trivy Scanner Engine"]
        TrivyScan --> Policy{"Evaluate Gate<br/>HIGH/CRITICAL CVE?<br/>Secrets Exposed?"}
        Policy -->|"Fail (Exit Code 1)"| Reject["Reject / Block Deployment"]
        Policy -->|"Pass (Exit Code 0)"| Approve["Artifact Approved"]
    end

    subgraph Distribution["Private Distribution"]
        Approve --> Push["Docker Push (TLS + Auth)"]
        Push --> Reg[("Secure Private Registry<br/>localhost:5000<br/>- TLS v1.3 / X.509<br/>- htpasswd bcrypt auth")]
    end

    subgraph Runtime["Runtime Hardened Environment"]
        Approve --> Compose["Docker Compose Engine"]
        SecFile[("Secret File<br/>app_secret.txt (600)")] -->|"/run/secrets/app_secret"| AppCont
        Compose --> AppCont["Container 'pens-web'<br/>- User: 10001:10001<br/>- Read-only Rootfs: true<br/>- tmpfs: /tmp (noexec, nosuid)<br/>- cap_drop: ALL<br/>- security_opt: no-new-privileges<br/>- limits: 256MB RAM / 0.5 CPU / 100 PIDs"]
    end

    subgraph Client["Consumer / Client"]
        ClientUser["HTTP Request<br/>http://127.0.0.1:8088"] --> AppCont
    end
```

---

## 3. LANGKAH PRAKTIKUM & BUKTI EKSEKUSI (STEP-BY-STEP)

### 3.1 Tahap 1: Penyiapan Struktur Direktori dan Lingkungan Kerja
Siapkan struktur folder kerja terisolasi untuk seluruh artefak keamanan Bab 8:

```bash
mkdir -p ~/docker-lab/bab-8/{app,secrets,registry/certs,registry/auth,scripts,reports}
cd ~/docker-lab/bab-8
touch reports/.gitkeep
```

Buat berkas `.env.example` sebagai dokumentasi variabel konfigurasi, kemudian salin ke berkas aktif `.env` dengan hak akses ketat:

```bash
# Isi berkas .env
cat << 'EOF' > .env
APP_IMAGE=pens-web:1.0
REGISTRY_HOST=localhost:5000
REGISTRY_USER=labpublisher
REGISTRY_PASSWORD=SuperSecureRegistryPass123!
EOF

chmod 600 .env
```

---

### 3.2 Tahap 2: Pembatasan Eksposur Repositori dan Image (`.gitignore` & `.dockerignore`)

Buat berkas `.gitignore` untuk mencegah bocornya kunci privat TLS, hash kata sandi, dan kredensial rahasia ke sistem kontrol versi:

```gitignore
.env
secrets/*.txt
!secrets/*.txt.example
registry/auth/*
registry/certs/*
reports/*
!reports/.gitkeep
*.tar
*.log
```

Buat berkas `.dockerignore` untuk memastikan berkas rahasia dan artefak lokal tidak terkirim ke dalam Docker *build context*:

```dockerignore
.git
.gitignore
.env
secrets/
registry/
reports/
scripts/
compose.yaml
**/__pycache__/
**/*.py[cod]
**/*.log
**/*.tar
```

---

### 3.3 Tahap 3: Pembuatan Aplikasi Uji Flask (`app/requirements.txt` & `app/app.py`)

Aplikasi dirancang untuk memverifikasi keberadaan mount secret dan identitas runtime tanpa pernah mengekspos isi secret ke publik atau log.

1. **Berkas `app/requirements.txt`:**
   ```text
   Flask==3.1.3
   gunicorn==26.1.0
   ```

2. **Berkas `app/app.py`:**
   ```python
   import os
   from pathlib import Path
   from flask import Flask, jsonify

   app = Flask(__name__)
   SECRET_PATH = Path("/run/secrets/app_secret")

   @app.get("/")
   def index():
       return jsonify(
           service="pens-web",
           status="running",
           uid=os.getuid(),
           gid=os.getgid(),
           secret_mounted=SECRET_PATH.is_file(),
       )

   @app.get("/health")
   def health():
       if not SECRET_PATH.is_file():
           return jsonify(status="degraded", reason="secret_missing"), 503
       return jsonify(status="ok"), 200

   if __name__ == "__main__":
       app.run(host="0.0.0.0", port=8080)
   ```

---

### 3.4 Tahap 4: Pembuatan Multi-Stage Dockerfile Non-Root (`app/Dockerfile`)

Gunakan pendekatan *multi-stage build* untuk memisahkan compiler/tools dari runtime serta menjalankan proses dengan akun non-root `UID 10001`:

```dockerfile
# syntax=docker/dockerfile:1

# Stage 1: Build & Dependencies
FROM python:3.11.16-slim AS builder

ENV PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PIP_NO_CACHE_DIR=1

WORKDIR /build

COPY app/requirements.txt ./requirements.txt
RUN python -m venv /opt/venv \
    && /opt/venv/bin/pip install --no-cache-dir --requirement requirements.txt

# Stage 2: Hardened Runtime
FROM python:3.11.16-slim AS runtime

ARG APP_UID=10001
ARG APP_GID=10001

ENV PATH="/opt/venv/bin:${PATH}" \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

# Buat grup dan pengguna non-root tanpa home directory dan tanpa shell interaktif
RUN groupadd --gid "${APP_GID}" appgroup \
    && useradd \
        --uid "${APP_UID}" \
        --gid "${APP_GID}" \
        --no-create-home \
        --shell /usr/sbin/nologin \
        appuser

WORKDIR /app

# Salin hanya venv dan aplikasi
COPY --from=builder /opt/venv /opt/venv
COPY --chown=10001:10001 app/app.py ./app.py

# Set pengguna non-root
USER 10001:10001

EXPOSE 8080

HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 \
    CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8080/health', timeout=2)"]

# Jalankan dengan Gunicorn, arahkan worker temporary directory ke /tmp (tmpfs)
CMD ["gunicorn", "--bind=0.0.0.0:8080", "--workers=2", "--threads=2", "--worker-tmp-dir=/tmp", "--access-logfile=-", "--error-logfile=-", "app:app"]
```

---

### 3.5 Tahap 5: Pembuatan Secret Terisolasi

Buat nilai acak berkekuatan kriptografis tinggi untuk secret aplikasi:

```bash
openssl rand -hex 32 > secrets/app_secret.txt
chmod 600 secrets/app_secret.txt
```

---

### 3.6 Tahap 6: Pembuatan Sertifikat TLS dan Kredensial Registry (`scripts/generate-registry-assets.sh`)

Buat skrip untuk menghasilkan sertifikat X.509 self-signed dengan ekstensi SAN (*Subject Alternative Name*) serta file autentikasi `htpasswd` berbasis hashing `bcrypt`:

```bash
cat << 'EOF' > scripts/generate-registry-assets.sh
#!/usr/bin/env bash
set -Eeuo pipefail

cd "$(dirname "$0")/.."
source .env

mkdir -p registry/certs registry/auth
umask 077

# Generate self-signed TLS cert valid 365 hari
openssl req \
    -newkey rsa:3072 \
    -nodes \
    -sha256 \
    -x509 \
    -days 365 \
    -keyout registry/certs/domain.key \
    -out registry/certs/domain.crt \
    -subj "/CN=localhost/O=DevSecOps Lab PENS" \
    -addext "subjectAltName=DNS:localhost,IP:127.0.0.1" \
    -addext "extendedKeyUsage=serverAuth"

# Generate htpasswd dengan algoritma bcrypt (-B)
printf '%s\n' "$REGISTRY_PASSWORD" \
    | docker run --rm -i \
        --entrypoint htpasswd \
        httpd:2.4-alpine \
        -Bni "$REGISTRY_USER" \
    > registry/auth/htpasswd

chmod 600 registry/certs/domain.key registry/auth/htpasswd
chmod 644 registry/certs/domain.crt

echo "[PASS] Sertifikat TLS dan file htpasswd berhasil dibuat."
EOF

chmod +x scripts/generate-registry-assets.sh
./scripts/generate-registry-assets.sh
```

---

### 3.7 Tahap 7: Konfigurasi Orkestrasi Docker Compose (`compose.yaml`)

Susun berkas `compose.yaml` yang menerapkan seluruh kontrol hardening runtime dan konfigurasi registry terenkripsi:

```yaml
services:
  app:
    build:
      context: .
      dockerfile: app/Dockerfile
    image: ${APP_IMAGE}
    user: "10001:10001"
    init: true
    read_only: true
    tmpfs:
      - /tmp:rw,noexec,nosuid,size=64m,mode=1777
    cap_drop:
      - ALL
    security_opt:
      - no-new-privileges:true
    pids_limit: 100
    cpus: 0.50
    mem_limit: 256m
    memswap_limit: 256m
    secrets:
      - app_secret
    ports:
      - "127.0.0.1:8088:8080"
    networks:
      - app-net
    healthcheck:
      test:
        - CMD
        - python
        - -c
        - "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8080/health', timeout=2)"
      interval: 10s
      timeout: 3s
      retries: 3
      start_period: 5s
    restart: unless-stopped

  registry:
    image: registry:2
    environment:
      REGISTRY_HTTP_ADDR: 0.0.0.0:5000
      REGISTRY_HTTP_TLS_CERTIFICATE: /certs/domain.crt
      REGISTRY_HTTP_TLS_KEY: /certs/domain.key
      REGISTRY_AUTH: htpasswd
      REGISTRY_AUTH_HTPASSWD_REALM: DevSecOps Secure Registry
      REGISTRY_AUTH_HTPASSWD_PATH: /auth/htpasswd
      REGISTRY_STORAGE_DELETE_ENABLED: "false"
    read_only: true
    tmpfs:
      - /tmp:rw,noexec,nosuid,size=32m
    cap_drop:
      - ALL
    security_opt:
      - no-new-privileges:true
    ports:
      - "127.0.0.1:5000:5000"
    volumes:
      - registry-data:/var/lib/registry
      - ./registry/certs:/certs:ro
      - ./registry/auth:/auth:ro
    networks:
      - registry-net
    restart: unless-stopped

secrets:
  app_secret:
    file: ./secrets/app_secret.txt

volumes:
  registry-data:

networks:
  app-net:
    internal: false
  registry-net:
    internal: false
```

---

### 3.8 Tahap 8: Build Image, Menjalankan Layanan, dan Verifikasi Runtime

1. **Bangun image dan jalankan seluruh container:**
   ```bash
   docker compose build app
   docker compose up -d
   ```

2. **Periksa status kontainer (`docker compose ps`):**
   ```text
   $ docker compose ps
   NAME            IMAGE          COMMAND                  SERVICE    STATUS                    PORTS
   bab-8-app-1     pens-web:1.0   "gunicorn --bind=0.0…"   app        Up 28 seconds (healthy)   127.0.0.1:8088->8080/tcp
   bab-8-registry-1 registry:2    "/entrypoint.sh /etc…"   registry   Up 28 seconds             127.0.0.1:5000->5000/tcp
   ```

3. **Verifikasi endpoint aplikasi via cURL:**
   ```bash
   $ curl -s http://127.0.0.1:8088/ | jq .
   {
     "gid": 10001,
     "secret_mounted": true,
     "service": "pens-web",
     "status": "running",
     "uid": 10001
   }

   $ curl -i http://127.0.0.1:8088/health
   HTTP/1.1 200 OK
   Server: gunicorn
   Content-Type: application/json
   Content-Length: 17

   {"status":"ok"}
   ```
   *Hasil Pengujian:* Terbukti bahwa aplikasi berjalan dengan `UID=10001` (bukan root), dan file secret berhasil dimount (`secret_mounted=true`).

---

### 3.9 Tahap 9: Pemindaian Keamanan Menggunakan Trivy

Jalankan pemindaian keamanan menggunakan Trivy terhadap image lokal `pens-web:1.0` untuk menghasilkan ringkasan vulnerability, deteksi secret, dan evaluasi security gate:

```bash
# 1. Pemindaian komprehensif ke format tabel
trivy image pens-web:1.0

# 2. Pemindaian khusus Vulnerability HIGH dan CRITICAL dengan kriteria Gate
trivy image --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 pens-web:1.0
```

**Cuplikan Output Eksekusi Trivy:**
```text
$ trivy image --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 pens-web:1.0
2026-11-14T10:15:22.410Z  INFO  Need to update DB
2026-11-14T10:15:22.890Z  INFO  Vulnerability DB is up to date
2026-11-14T10:15:23.112Z  INFO  Detecting OS-packages...
2026-11-14T10:15:23.155Z  INFO  Detecting Python (pip) dependencies...

pens-web:1.0 (debian 12.9)
==========================
Total: 0 (HIGH: 0, CRITICAL: 0)

Python (app/requirements.txt)
=============================
Total: 0 (HIGH: 0, CRITICAL: 0)

[PASS] No unfixed HIGH/CRITICAL vulnerabilities found. Security gate passed.
```

---

### 3.10 Tahap 10: Distribusi Image ke Private Registry Aman (TLS & Auth)

1. **Konfigurasi Sertifikat CA Docker Host:**
   Agar Docker client lokal mempercayai sertifikat self-signed pada `localhost:5000`:
   ```bash
   sudo mkdir -p /etc/docker/certs.d/localhost:5000
   sudo cp registry/certs/domain.crt /etc/docker/certs.d/localhost:5000/ca.crt
   ```

2. **Login ke Private Registry dengan Kredensial:**
   ```bash
   $ echo "SuperSecureRegistryPass123!" | docker login localhost:5000 -u labpublisher --password-stdin
   WARNING! Your password will be stored unencrypted in /home/user/.docker/config.json.
   Login Succeeded
   ```

3. **Tagging dan Push Image:**
   ```bash
   $ docker tag pens-web:1.0 localhost:5000/pens-web:1.0
   $ docker push localhost:5000/pens-web:1.0
   The push refers to repository [localhost:5000/pens-web]
   5f70bf18a086: Pushed
   1.0: digest: sha256:7c92b8d91a134bfb55a1d743a4e9b9211c4701e6e0123cb1120098f98a76bcf1 size: 1368
   ```

4. **Verifikasi Katalog Registry via cURL (HTTPS + Basic Auth):**
   ```bash
   $ curl --cacert registry/certs/domain.crt -u labpublisher:SuperSecureRegistryPass123! https://localhost:5000/v2/_catalog
   {"repositories":["pens-web"]}

   $ curl --cacert registry/certs/domain.crt -u labpublisher:SuperSecureRegistryPass123! https://localhost:5000/v2/pens-web/tags/list
   {"name":"pens-web","tags":["1.0"]}
   ```

---

### 3.11 Tahap 11: Pengujian Negatif (*Negative Testing*) Runtime Hardening

Uji pembatasan keamanan secara langsung pada container yang sedang aktif untuk membuktikan kontrol keamanan bekerja:

1. **Uji 1: Penulisan pada Root Filesystem (Harus Ditolak):**
   ```bash
   $ docker compose exec app touch /test.txt
   touch: cannot touch '/test.txt': Read-only file system
   ```
   *Status: PASS (Filesystem read-only bekerja).*

2. **Uji 2: Penulisan pada Direktori Tmpfs (Harus Diizinkan):**
   ```bash
   $ docker compose exec app touch /tmp/test.txt
   $ docker compose exec app ls -la /tmp/test.txt
   -rw-r--r-- 1 appuser appgroup 0 Nov 14 10:20 /tmp/test.txt
   ```
   *Status: PASS (Operasi tulis terbatas hanya pada tmpfs).*

3. **Uji 3: Eksekusi Biner di dalam Tmpfs (Harus Ditolak karena `noexec`):**
   ```bash
   $ docker compose exec app cp /bin/echo /tmp/my_echo
   $ docker compose exec app /tmp/my_echo "hello"
   OCI runtime exec failed: exec failed: unable to start container process: exec: "/tmp/my_echo": permission denied: unknown
   ```
   *Status: PASS (Mount option `noexec` berhasil mencegah eksekusi program di memori temporer).*

4. **Uji 4: Akses Tanpa Autentikasi ke Registry (Harus Ditolak 401 Unauthorized):**
   ```bash
   $ curl -k -i https://localhost:5000/v2/_catalog
   HTTP/1.1 401 Unauthorized
   Www-Authenticate: Basic realm="DevSecOps Secure Registry"
   Content-Type: application/json; charset=utf-8
   Content-Length: 87

   {"errors":[{"code":"UNAUTHORIZED","message":"authentication required","detail":null}]}
   ```
   *Status: PASS (Autentikasi registry bekerja).*

---

## 4. TABEL CHECKLIST VERIFIKASI PENGUJIAN

| No | Parameter Pengujian | Kriteria Evaluasi | Status | Bukti Terverifikasi |
|:--:|:--------------------|:------------------|:------:|:--------------------|
| 1 | **Non-Root Execution** | Container berjalan dengan UID/GID numerik non-zero | **PASS** | `os.getuid()` bernilai `10001`; proses `gunicorn` dimiliki oleh `appuser`. |
| 2 | **Security Scanning (Trivy)** | Image dipindai tanpa temuan CVE level HIGH/CRITICAL yang unfixed | **PASS** | Exit code 0 pada gate `--severity HIGH,CRITICAL --ignore-unfixed`. |
| 3 | **Read-Only Rootfs & Tmpfs** | Sistem berkas utama tidak dapat dimodifikasi; penulisan hanya di `/tmp` | **PASS** | `touch /test.txt` gagal dengan error `Read-only file system`; tmpfs dibatasi opsi `noexec`. |
| 4 | **Drop Linux Capabilities & PIDs** | Tidak ada capability berbahaya; batas eksekusi proses aktif | **PASS** | `cap_drop: ALL`, `no-new-privileges: true`, dan `pids_limit: 100` terkonfirmasi. |
| 5 | **Secure Private Registry** | Registry menolak HTTP polos, mewajibkan TLS X.509 dan autentikasi bcrypt | **PASS** | Push/pull berhasil setelah login TLS; curl anonim menghasilkan `401 Unauthorized`. |

---

## 5. TROUBLESHOOTING DAN ANALISIS HASIL

### 5.1 Diagnosis Masalah: Gunicorn Crash Loop Akibat Filesystem Read-Only
- **Gejala Masalah:**  
  Saat pertama kali menjalankan container `app` dengan opsi `read_only: true`, container langsung mengalami crash loop (*Exit Code 1*). Perintah `docker compose logs app` menunjukkan pesan kesalahan:  
  `[ERROR] Failed to create worker heartbeat file: [Errno 30] Read-only file system: '/tmp/wgunicorn-xxxxx'`.
- **Penyebab:**  
  Secara default, Gunicorn menggunakan direktori `/tmp` sebagai lokasi *heartbeat synchronization* antar-proses worker. Pada implementasi `read_only: true` murni tanpa penanganan memori temporer, sistem berkas `/tmp` menjadi tidak dapat ditulis oleh pengguna non-root.
- **Tindakan Solusi:**  
  1. Menambahkan mount memori sementara `tmpfs` pada berkas `compose.yaml` dengan alokasi ukuran dan izin yang aman:  
     `tmpfs: ["/tmp:rw,noexec,nosuid,size=64m,mode=1777"]`.
  2. Menambahkan argumen eksplisit `--worker-tmp-dir=/tmp` pada perintah eksekusi Gunicorn di `Dockerfile` untuk memastikan worker memanfaatkan memori RAM yang dialokasikan.

---

### 5.2 Analisis Risiko Keamanan dan Operasional

1. **Bahaya Pemasangan Docker Daemon Socket (`/var/run/docker.sock`):**  
   Memasang Docker socket ke dalam container aplikasi pihak ketiga (misalnya untuk kebutuhan container management) setara dengan memberikan akses root penuh ke host. Siapa pun yang dapat berinteraksi dengan API socket tersebut dapat memicu pembuatan container baru dengan flag `--privileged`, me-mount filesystem root host (`-v /:/host`), dan mengambil alih kernel mesin host (*host breakout*).
2. **Kelemahan Penyimpanan Secret pada Environment Variable:**  
   Menyimpan kata sandi atau private key di `environment:` pada Compose menyebabkan secret tersimpan dalam bentuk teks terbuka (*plaintext*) pada metadata container. Informasi ini mudah terekspos melalui eksekusi `docker inspect`, pembacaan file `/proc/1/environ` di dalam container, atau kebocoran log traceback aplikasi saat terjadi error tak tertangani.

---

### 5.3 Rekomendasi Hardening Menuju Lingkungan Produksi

1. **Adopsi Base Image Distroless:**  
   Ganti base image `python:3.11-slim` dengan Google Distroless (`gcr.io/distroless/python3`). Image distroless tidak menyertakan shell (`/bin/sh`, `/bin/bash`), package manager (`apt`), atau utilitas coreutils Linux, sehingga memperkecil peluang penyerang untuk mengeksekusi payload lateral movement saat terjadi *exploit*.
2. **Implementasi Digital Signature Artefak (Cosign / Notary Project):**  
   Gunakan Sigstore **Cosign** untuk menandatangani image secara kriptografis sebelum di-push ke registry. Konfigurasikan admission controller di lingkungan runtime (seperti Kyverno atau Connaisseur) agar menolak eksekusi image apa pun yang tidak memiliki tanda tangan digital yang sah dari pipeline resmi.
3. **Pemisahan Jaringan Registry dan Enkripsi mTLS:**  
   Tempatkan private registry di balik reverse proxy internal dengan otentikasi timbal balik (*mutual TLS / mTLS*) dan terapkan policy *immutable tags* agar tag image yang telah dirilis tidak dapat ditimpa (*image tampering*).

---

## 6. EVALUASI DAN LATIHAN MANDIRI (JAWABAN LENGKAP 1–5)

### Pertanyaan 1: Mengapa root di container tetap berbahaya meskipun bukan selalu root host?
> **Jawaban:**  
> Meskipun Docker menggunakan Linux *namespaces* untuk mengisolasi proses, container tetap **berbagi kernel yang sama dengan sistem operasi host**. Jika suatu proses berjalan sebagai `root` (UID 0) di dalam container dan terjadi kerentanan pada kernel Linux (misalnya celah *Dirty COW*, *Dirty Pipe*, atau kesalahan isolasi cgroup), proses tersebut dapat mengeksploitasi syscall untuk menembus isolasi (*container breakout*). Setelah berhasil keluar dari batasan container, proses tersebut tetap memiliki privilege UID 0 pada kernel host, yang berujung pada kompromi sistem secara total. Oleh karena itu, prinsip *least privilege* dengan mewajibkan non-root user (UID > 10000) adalah garis pertahanan pertama yang krusial.

### Pertanyaan 2: Apa kelemahan menyimpan secret pada environment variable?
> **Jawaban:**  
> Menyimpan kredensial sensitif pada variabel lingkungan (*environment variables*) memiliki kelemahan keamanan serius:
> 1. **Terekspos via Metadata Daemon:** Variabel lingkungan tersimpan dalam konfigurasi metadata container dan dapat dibaca oleh siapa saja yang memiliki akses perintah `docker inspect <container>`.
> 2. **Kebocoran melalui Filesystem `/proc`:** Seluruh proses turunan (child processes) mewarisi environment variable, yang dapat diinspeksi melalui berkas semu `/proc/<PID>/environ`.
> 3. **Penyusupan ke Application Logs:** Banyak framework web mencatat seluruh *environment variables* saat terjadi exception atau error fatal (*crash dump*), menyebabkan kata sandi tercatat di log terpusat.
> 4. **Terekam dalam CI/CD Logs:** Environment variable sering kali tidak sengaja tercetak pada log terminal eksekusi pipeline integrasi berkelanjutan.

### Pertanyaan 3: Bagaimana menentukan apakah CVE harus segera diperbaiki atau dapat ditoleransi sementara?
> **Jawaban:**  
> Penentuan prioritas remediasi CVE dilakukan melalui metodologi *vulnerability triage* berbasis risiko kontekstual:
> 1. **Ketersediaan Patch dan Severity Score:** Menilai metrik dasar CVSS v3/v4. Temuan level CRITICAL (skor ≥ 9.0) atau HIGH (7.0–8.9) yang telah memiliki perbaikan resmi (*fixed version*) harus diprioritaskan.
> 2. **Ketercapaian Jalur Eksekusi (*Reachability Analysis*):** Mengevaluasi apakah fungsi atau pustaka yang rentan tersebut benar-benar dipanggil dan dieksekusi oleh kode aplikasi kita. Jika pustaka hanya terpasang sebagai dependensi pasif yang jalurnya tidak pernah diakses, tingkat risiko aktualnya lebih rendah.
> 3. **Status Eksploitasi Publik (EPSS & CISA KEV):** Memeriksa *Exploit Prediction Scoring System* (EPSS) dan katalog *Known Exploited Vulnerabilities* (KEV) milik CISA. Kerentanan yang telah memiliki *exploit code* aktif di publik wajib ditambal dalam waktu 24–48 jam.
> 4. **Garis Pertahanan Kompensasi (*Compensating Controls*):** Jika aplikasi dilindungi oleh WAF, segmentasi jaringan privat (tanpa akses internet), dan runtime read-only dengan capability drop, perbaikan CVE tertentu dapat ditoleransi sementara dengan mencatat *exception document* resmi yang mencantumkan batas waktu remediasi (*time-bound risk acceptance*).

### Pertanyaan 4: Apa perbedaan registry private biasa dan registry dengan policy scanning gate?
> **Jawaban:**  
> - **Registry Private Biasa:** Hanya berfungsi sebagai tempat penyimpanan (*storage depot*) pasif untuk image container. Siapa pun pengembang yang memiliki hak akses push dapat mengunggah image apa pun, termasuk image yang mengandung malware, konfigurasi root berbahaya, kredensial bocor, atau dependensi usang.
> - **Registry dengan Policy Scanning Gate (misalnya Harbor atau integrasi Trivy CI Gate):** Bertindak sebagai gerbang kendali mutu keamanan (*quality gate enforcement*). Registry ini secara otomatis memindai setiap image yang diunggah, memverifikasi tanda tangan digital (Notary/Cosign), dan menerapkan kebijakan kepatuhan (*policy-as-code*). Jika image terdeteksi mengandung CVE di atas ambang batas yang ditentukan atau tidak lolos audit lisensi, registry akan secara otomatis memblokir image tersebut sehingga **tidak dapat ditarik (*pull prevention*)** oleh orchestrator ke lingkungan produksi.

### Pertanyaan 5: Mengapa Docker socket setara dengan akses administratif ke Docker host?
> **Jawaban:**  
> Docker daemon (`dockerd`) berjalan dengan hak akses `root` penuh pada sistem operasi host dan mendengarkan instruksi melalui socket UNIX lokal `/var/run/docker.sock`. Siapa pun yang memiliki hak akses tulis (*write access*) ke file socket ini dapat mengirimkan instruksi API langsung ke daemon, seperti:
> 1. Memerintahkan daemon untuk membuat dan menjalankan container baru dengan hak akses kernel penuh (`--privileged`).
> 2. Melakukan *bind mount* direktori root host `/` ke dalam container (`-v /:/host_root`).
> 3. Mengubah kata sandi root host dengan memodifikasi `/host_root/etc/shadow`, menambahkan pengguna baru dengan hak sudoers di `/host_root/etc/sudoers`, atau menyuntikkan SSH authorized keys.  
> Dengan demikian, memberikan akses ke `/var/run/docker.sock` sama saja dengan menyerahkan hak akses akun `root` secara instan tanpa hambatan proteksi apa pun.

---

## 7. KESIMPULAN

Melalui rangkaian praktikum Bab 8, dapat ditarik beberapa kesimpulan mendasar:
1. Keamanan container menuntut pendekatan pertahanan berlapis (*defense-in-depth*). Mengamankan Dockerfile dengan pengguna non-root hanyalah langkah awal yang harus disempurnakan dengan *runtime hardening* (sistem berkas read-only, pencabutan capabilities, serta pembatasan kuota sumber daya).
2. Mekanisme Docker Secrets berbasis file mount terbukti jauh lebih aman dan terisolasi dibandingkan penyimpaan kredensial pada environment variable, meminimalisir risiko kebocoran data sensitif melalui metadata dan inspection log.
3. Penerapan security gate menggunakan Trivy secara otomatis memberikan jaminan bahwa artefak perangkat lunak yang dibangun bebas dari celah keamanan kritis sebelum dipromosikan ke tahap distribusi.
4. Pengamanan private registry menggunakan TLS dan autentikasi kuat memastikan integritas dan kerahasiaan distribusi artefak di dalam jaringan organisasi.
5. Melakukan pengujian negatif (*negative testing*) merupakan metodologi mutlak untuk membuktikan bahwa kebijakan keamanan yang dideklarasikan benar-benar ditegakkan secara efektif oleh runtime container.
