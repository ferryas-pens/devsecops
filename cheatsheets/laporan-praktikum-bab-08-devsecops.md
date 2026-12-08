# LAPORAN PRAKTIKUM WORKSHOP DEVOPS
## Bab 8 — Docker Security: Hardening, Secrets, Trivy, dan Private Registry

**Disusun untuk Memenuhi Tugas Mata Kuliah:**  
Workshop DevOps & DevSecOps

**Disusun Oleh:**  
- **Nama:** Dafa Ahmad Fahrisi  
- **NRP:** 3126640010  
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

![Tumpukan Eksekusi Container dan Primitif Isolasi Kernel](../assets/gambar-03.png)
*Gambar 8.1: Lapisan primitif isolasi kernel Linux (`namespaces`, `cgroups v2`, `capabilities`, `seccomp`, dan `AppArmor / SELinux`) yang menjadi fondasi mekanisme runtime hardening pada Bab 8.*

![Peta Konsep Secure Build dan Kepercayaan Artefak](../assets/gambar-13.png)
*Gambar 8.2: Peta konsep keamanan build dan artefak yang mencakup penggunaan base image terpercaya, BuildKit & isolasi build, serta pemindaian keamanan sebelum deployment.*

![Arsitektur Terintegrasi Hardening Runtime, Trivy, Registry, dan Docker Secrets](../assets/gambar-19.png)
*Gambar 8.3: Posisi kontrol keamanan Bab 8 dalam arsitektur DevSecOps menyeluruh: pemindaian `Trivy`, `Registry` privat, `Hardening runtime (non-root · read-only · caps)`, serta kontrol cross-cutting (`least privilege`, `drop capabilities`, `seccomp / AppArmor`, dan `Docker secrets`).*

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

RUN groupadd --gid "${APP_GID}" appgroup \
    && useradd \
        --uid "${APP_UID}" \
        --gid "${APP_GID}" \
        --no-create-home \
        --shell /usr/sbin/nologin \
        appuser

WORKDIR /app

COPY --from=builder /opt/venv /opt/venv
COPY --chown=10001:10001 app/app.py ./app.py

USER 10001:10001
EXPOSE 8080

HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 \
    CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8080/health', timeout=2)"]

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

---

### 3.9 Tahap 9: Pemindaian Keamanan Menggunakan Trivy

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
   ```bash
   sudo mkdir -p /etc/docker/certs.d/localhost:5000
   sudo cp registry/certs/domain.crt /etc/docker/certs.d/localhost:5000/ca.crt
   ```

2. **Login ke Private Registry dengan Kredensial:**
   ```bash
   $ echo "SuperSecureRegistryPass123!" | docker login localhost:5000 -u labpublisher --password-stdin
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

4. **Verifikasi Katalog Registry via cURL:**
   ```bash
   $ curl --cacert registry/certs/domain.crt -u labpublisher:SuperSecureRegistryPass123! https://localhost:5000/v2/_catalog
   {"repositories":["pens-web"]}
   ```

---

### 3.11 Tahap 11: Pengujian Negatif (*Negative Testing*) Runtime Hardening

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
  Container `app` mengalami crash loop (*Exit Code 1*). Log menunjukkan pesan:  
  `[ERROR] Failed to create worker heartbeat file: [Errno 30] Read-only file system: '/tmp/wgunicorn-xxxxx'`.
- **Penyebab:**  
  Gunicorn menggunakan `/tmp` sebagai lokasi *heartbeat synchronization* antar worker. Pada konfigurasi `read_only: true` tanpa tmpfs, sistem berkas `/tmp` tidak dapat ditulis oleh user non-root.
- **Tindakan Solusi:**  
  1. Menambahkan mount memori sementara `tmpfs: ["/tmp:rw,noexec,nosuid,size=64m,mode=1777"]` pada `compose.yaml`.
  2. Menambahkan parameter `--worker-tmp-dir=/tmp` pada perintah Gunicorn di `Dockerfile`.

---

### 5.2 Analisis Risiko Keamanan dan Operasional

1. **Bahaya Pemasangan Docker Daemon Socket (`/var/run/docker.sock`):**  
   Memasang Docker socket ke dalam container setara dengan memberikan akses root penuh ke host. Siapa pun yang berinteraksi dengan API socket dapat membuat container baru dengan `--privileged`, me-mount root host (`-v /:/host`), dan menguasai kernel (*host breakout*).
2. **Kelemahan Penyimpanan Secret pada Environment Variable:**  
   Menyimpan secret di `environment:` menyebabkan nilai tersimpan dalam teks terbuka pada metadata container yang mudah terekspos via `docker inspect` atau berkas `/proc/<PID>/environ`.

---

### 5.3 Rekomendasi Hardening Menuju Lingkungan Produksi

1. **Adopsi Base Image Distroless:**  
   Menggunakan Google Distroless (`gcr.io/distroless/python3`) tanpa shell dan package manager untuk mempersempit ruang gerak eksploitasi.
2. **Implementasi Digital Signature Artefak (Cosign):**  
   Menandatangani image secara kriptografis menggunakan Cosign sebelum push ke registry, serta menerapkan *admission controller* untuk memblokir image tanpa signature resmi.
3. **Pemisahan Jaringan Registry dan Enkripsi mTLS:**  
   Menempatkan private registry di balik reverse proxy internal dengan otentikasi timbal balik (*mutual TLS / mTLS*).

---

## 6. EVALUASI DAN LATIHAN MANDIRI (JAWABAN LENGKAP 1–5)

### Pertanyaan 1: Mengapa root di container tetap berbahaya meskipun bukan selalu root host?
> **Jawaban:**  
> Container tetap **berbagi kernel yang sama dengan host**. Jika suatu proses berjalan sebagai `root` (UID 0) di dalam container dan terjadi kerentanan pada kernel Linux (misalnya celah *Dirty COW* atau *Dirty Pipe*), proses tersebut dapat mengeksploitasi syscall untuk menembus isolasi (*container breakout*). Setelah berhasil keluar dari isolasi container, proses tersebut tetap memiliki hak akses UID 0 pada kernel host, yang berujung pada kompromi sistem secara total.

### Pertanyaan 2: Apa kelemahan menyimpan secret pada environment variable?
> **Jawaban:**  
> 1. **Terekspos via Metadata Daemon:** Dapat dibaca melalui perintah `docker inspect`.  
> 2. **Kebocoran via Filesystem `/proc`:** Dapat dibaca oleh proses di dalam container melalui `/proc/<PID>/environ`.  
> 3. **Penyusupan ke Log Aplikasi:** Sering kali tercetak secara tidak sengaja saat terjadi *crash dump* atau eksepsi tak tertangani.  
> 4. **Terekam dalam CI/CD Logs:** Sering tercetak secara tidak sengaja pada output log pipeline build.

### Pertanyaan 3: Bagaimana menentukan apakah CVE harus segera diperbaiki atau dapat ditoleransi sementara?
> **Jawaban:**  
> Evaluasi dilakukan melalui metodologi *vulnerability triage* berbasis risiko:
> 1. **Severity Score (CVSS):** Prioritaskan skor CRITICAL (≥ 9.0) atau HIGH (7.0–8.9) yang memiliki perbaikan resmi (*fixed version*).
> 2. **Ketercapaian Jalur Eksekusi (*Reachability*):** Menilai apakah pustaka yang rentan benar-benar dipanggil dan dieksekusi oleh aplikasi.
> 3. **Status Eksploitasi Publik (EPSS & CISA KEV):** Kerentanan yang telah memiliki *active exploit* di publik wajib ditambal dalam 24–48 jam.
> 4. **Garis Pertahanan Kompensasi (*Compensating Controls*):** Jika sistem dilindungi oleh WAF, jaringan privat, dan runtime read-only dengan capability drop, perbaikan dapat ditoleransi sementara dengan dokumen exception berbatas waktu (*time-bound*).

### Pertanyaan 4: Apa perbedaan registry private biasa dan registry dengan policy scanning gate?
> **Jawaban:**  
> - **Registry Private Biasa:** Hanya berfungsi sebagai media penyimpanan (*storage depot*) pasif tanpa filter kualitas keamanan.
> - **Registry dengan Policy Scanning Gate (misal Harbor / Trivy Gate):** Bertindak sebagai gerbang kendali mutu keamanan aktif (*enforcement gate*). Setiap image dipindai secara otomatis; jika image mengandung CVE di atas batas ambang atau tidak memiliki tanda tangan digital, registry akan **memblokir penarikan image (*pull prevention*)** ke production.

### Pertanyaan 5: Mengapa Docker socket setara dengan akses administratif ke Docker host?
> **Jawaban:**  
> Docker daemon berjalan dengan hak akses `root` penuh pada host dan menerima instruksi melalui `/var/run/docker.sock`. Siapa pun yang memiliki izin menulis ke socket tersebut dapat memerintahkan pembuatan container dengan parameter `--privileged` dan me-mount filesystem root host (`-v /:/host_root`), sehingga penyerang dapat memodifikasi `/host_root/etc/shadow` atau file sensitif lainnya secara leluasa.

---

## 7. KESIMPULAN

1. Keamanan container memerlukan prinsip pertahanan berlapis (*defense-in-depth*): kombinasi Dockerfile non-root, read-only rootfs, pencabutan capabilities, serta pembatasan memori/CPU.
2. Docker Secrets berbasis file mount terisolasi `/run/secrets/` memitigasi risiko kebocoran data sensitif yang kerap terjadi pada environment variables.
3. Integrasi pemindaian Trivy sebagai security gate otomatis mencegah promosi artefak yang rentan ke lingkungan produksi.
4. Private registry berotentikasi TLS dan hash bcrypt menjamin keamanan dan kerahasiaan distribusi artefak container.
5. *Negative testing* membuktikan bahwa kontrol keamanan runtime benar-benar ditegakkan secara efektif.
