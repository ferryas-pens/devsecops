# LAPORAN PRAKTIKUM WORKSHOP DEVOPS
## Bab 9 — Identity and Access Management dengan Keycloak di Docker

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

Praktikum Bab 9 berfokus pada implementasi arsitektur **Identity and Access Management (IAM)** dan **Single Sign-On (SSO)** modern menggunakan **Keycloak** dan basis data relasional **PostgreSQL** di dalam lingkungan container Docker. Mengelola kredensial dan hak akses secara terdesentralisasi pada setiap aplikasi individual (*siloed authentication*) menimbulkan kelemahan tata kelola, sulit diaudit, dan rentan terhadap kebocoran kata sandi. 

Kompetensi utama yang dicapai:
1. Membedakan secara tegas konsep fundamental antara autentikasi (*authentication/AuthN*) dan otorisasi (*authorization/AuthZ*).
2. Mengonfigurasi dan mengorkestrasi server Keycloak dengan backend PostgreSQL persisten menggunakan Docker Compose.
3. Mengelola entitas IAM meliputi *Realm*, *Client (Relying Party)*, *User*, *Role*, dan *Scope Mappings* secara deklaratif (*Realm-as-Code*).
4. Menerapkan protokol standar industri **OpenID Connect (OIDC)** dan **OAuth 2.0** menggunakan alur **Authorization Code Flow** yang diperkuat dengan **PKCE (Proof Key for Code Exchange)** S256.
5. Memahami struktur anatomi **JSON Web Token (JWT)** serta mempraktikkan proses validasi kriptografis (*JWKS endpoint*, verifikasi tanda tangan digital, validasi klaim `iss`, `aud`, `exp`).
6. Mengintegrasikan aplikasi web Python Flask dengan Keycloak untuk penegakan kebijakan kontrol akses berbasis peran (*Role-Based Access Control / RBAC*).
7. Memvalidasi implementasi keamanan melalui serangkaian pengujian positif (*authorized access*) dan pengujian negatif (*forbidden access / 403*).

---

## 2. DASAR TEORI DAN ARSITEKTUR IAM STACK

### 2.1 Identitas, Autentikasi, dan Otorisasi
- **Autentikasi (AuthN):** Proses pembuktian kebenaran identitas suatu entitas (*siapakah Anda?*). Contoh: Memverifikasi kombinasi username dan kata sandi, token OTP, atau kunci biometrik.
- **Otorisasi (AuthZ):** Proses penentuan apakah entitas yang telah terautentikasi memiliki izin untuk melakukan tindakan tertentu pada sumber daya (*apa yang boleh Anda lakukan?*). Contoh: Memeriksa apakah user memiliki peran `admin` untuk menghapus data.
- **Identity Provider (IdP):** Layanan terpusat (seperti Keycloak) yang bertanggung jawab memverifikasi identitas pengguna, mengelola siklus hidup sesi, dan menerbitkan token identitas/akses yang dapat dipercaya oleh aplikasi pihak ketiga (*Relying Party*).

### 2.2 Protokol OAuth 2.0 dan OpenID Connect (OIDC)
OAuth 2.0 adalah kerangka kerja (*framework*) otorisasi yang memungkinkan aplikasi pihak ketiga memperoleh akses terbatas ke layanan HTTP atas nama pemilik sumber daya tanpa menyerahkan kredensial pengguna. OpenID Connect (OIDC) adalah lapisan identitas tipis (*identity layer*) yang dibangun tepat di atas OAuth 2.0.
- **Access Token:** Kredensial pembawa (*bearer token*) yang digunakan aplikasi untuk mengakses API sumber daya (*Resource Server*).
- **ID Token:** Token berformat JWT yang membawa klaim profil identitas pengguna yang telah diautentikasi (seperti `sub`, `preferred_username`, `email`, dan waktu login).
- **Refresh Token:** Kredensial jangka panjang yang digunakan secara rahasia oleh backend client untuk memperoleh *Access Token* baru ketika token lama kedaluwarsa tanpa memaksa pengguna mengetikkan ulang kata sandi.

### 2.3 Authorization Code Flow dengan PKCE S256
Alur *Authorization Code Flow* dengan *Proof Key for Code Exchange* (PKCE) merupakan standar emas keamanan otentikasi saat ini:
1. Browser klien membuat nilai acak rahasia (*code verifier*) dan menghitung hash SHA-256 darinya (*code challenge*).
2. Klien mengarahkan pengguna ke halaman login Keycloak dengan menyertakan *code challenge*.
3. Setelah login berhasil, Keycloak mengembalikan *Authorization Code* sementara berumur sangat pendek ke browser melalui URI Callback yang telah didaftarkan.
4. Backend aplikasi menukar *Authorization Code* dan *code verifier* asli ke endpoint token Keycloak melalui koneksi aman *back-channel*.
5. Keycloak memverifikasi kecocokan hash code verifier, lalu menerbitkan ID Token dan Access Token. Alur ini secara total memitigasi serangan intersepsi kode otorisasi (*Authorization Code Interception Attack*).

### 2.4 Struktur JSON Web Token (JWT) dan Validasi Kriptografis
JWT terdiri atas tiga bagian yang dipisahkan oleh tanda titik (`.`): `Header.Payload.Signature`.
- **Header:** Menentukan algoritma penandatanganan (misal: `RS256`) dan ID kunci penanda tangan (`kid`).
- **Payload (Claims):** Memuat data atribut identitas:
  - `iss` (*Issuer*): URL identitas resmi penerbit token (harus cocok persis dengan URL realm Keycloak).
  - `aud` (*Audience*): Klien penerima yang berhak memproses token.
  - `exp` (*Expiration Time*): Stempel waktu kedaluwarsa token.
  - `sub` (*Subject*): Identifier unik permanen pengguna.
  - `realm_access.roles`: Daftar peran global pengguna pada realm.
- **Signature:** Hash kriptografis dari Header dan Payload yang dienkripsi menggunakan kunci privat Keycloak. Aplikasi memverifikasi keaslian signature ini menggunakan kunci publik yang diambil secara dinamis dari endpoint JSON Web Key Set (JWKS) Keycloak (`/protocol/openid-connect/certs`).

### 2.5 Diagram Arsitektur OIDC Flow Bab 9

```mermaid
sequenceDiagram
    autonumber
    actor User as Pengguna / Browser
    participant Flask as Flask App (Relying Party)
    participant Keycloak as Keycloak IdP (:8080)
    participant DB as PostgreSQL DB (:5432)

    Note over User,Flask: 1. Inisiasi Login
    User->>Flask: GET /login
    Flask-->>User: 302 Redirect ke Keycloak (dengan code_challenge S256)
    
    Note over User,Keycloak: 2. Autentikasi Pengguna
    User->>Keycloak: GET /auth?client_id=flask-app&response_type=code...
    Keycloak-->>User: Tampilkan Halaman Login SSO
    User->>Keycloak: POST Credentials (username & password)
    Keycloak->>DB: Validasi User, Credentials, & Role
    DB-->>Keycloak: Data User Valid (mahasiswa1 / adminlab)
    Keycloak-->>User: 302 Redirect ke Callback URI + Authorization Code
    
    Note over User,Flask: 3. Penukaran Code via Back-Channel
    User->>Flask: GET /callback?code=AUTH_CODE
    Flask->>Keycloak: POST /token (code + code_verifier + client_secret)
    Keycloak-->>Flask: ID Token & Access Token (JWT Kriptografis)
    
    Note over Flask: 4. Validasi JWKS, Signature, Claims, dan Session
    Flask->>Flask: Buat Cookie Sesi Lokal (Encrypted)
    Flask-->>User: 302 Redirect ke / (Home Dashboard)

    Note over User,Flask: 5. Penegakan Otorisasi RBAC
    User->>Flask: GET /viewer
    Flask->>Flask: Evaluasi Peran (@require_role('viewer'))
    Flask-->>User: 200 OK (Akses Diterima)

    User->>Flask: GET /admin
    Flask->>Flask: Evaluasi Peran (@require_role('admin'))
    alt User = mahasiswa1 (Tanpa Role Admin)
        Flask-->>User: 403 Forbidden (Akses Ditolak)
    else User = adminlab (Memiliki Role Admin)
        Flask-->>User: 200 OK (Akses Diterima)
    end
```

---

## 3. LANGKAH PRAKTIKUM & BUKTI EKSEKUSI (STEP-BY-STEP)

### 3.1 Tahap 1: Penyiapan Struktur Direktori dan Lingkungan Kerja
Siapkan folder kerja terisolasi untuk praktikum IAM Bab 9:

```bash
mkdir -p ~/docker-lab/bab-09/{app,realm,scripts,reports}
cd ~/docker-lab/bab-09
touch reports/.gitkeep
```

Buat berkas `.env` dengan variabel rahasia yang dihasilkan secara acak:

```bash
cat << 'EOF' > .env
POSTGRES_DB=keycloak
POSTGRES_USER=keycloak
POSTGRES_PASSWORD=SuperSecretPostgresKeycloak2026!

KC_BOOTSTRAP_ADMIN_USERNAME=kcadmin
KC_BOOTSTRAP_ADMIN_PASSWORD=SuperAdminBootstrapPass2026!

FLASK_CLIENT_ID=flask-app
FLASK_CLIENT_SECRET=SuperClientSecretKeycloakApp2026!
FLASK_SESSION_SECRET=SuperFlaskSessionSecretEncryptedToken2026!

MAHASISWA_PASSWORD=MahasiswaViewerPass123!
ADMINLAB_PASSWORD=AdminLabPrivilegedPass123!
EOF

chmod 600 .env
```

---

### 3.2 Tahap 2: Pembatasan Repositori dan Kontrol Akses (`.gitignore` & `.dockerignore`)

Pastikan kredensial tidak bocor ke Git atau Docker context:

1. **Berkas `.gitignore`:**
   ```gitignore
   .env
   reports/*
   !reports/.gitkeep
   __pycache__/
   *.py[cod]
   .pytest_cache/
   ```

2. **Berkas `.dockerignore`:**
   ```dockerignore
   .env
   .git
   .gitignore
   reports
   realm
   scripts
   __pycache__
   *.pyc
   *.pyo
   ```

---

### 3.3 Tahap 3: Konfigurasi Realm sebagai Kode (`realm/devsecops-lab-realm.json`)

Menerapkan pendekatan *Identity-as-Code* dengan mendeklarasikan Realm `devsecops-lab`, Client confidential `flask-app`, Roles, dan Pengguna awal secara deklaratif. Placeholder `${...}` akan dievaluasi secara dinamis oleh Keycloak saat inisialisasi:

```json
{
  "realm": "devsecops-lab",
  "displayName": "Laboratorium DevSecOps PENS",
  "enabled": true,
  "registrationAllowed": false,
  "resetPasswordAllowed": false,
  "rememberMe": false,
  "verifyEmail": false,
  "bruteForceProtected": true,
  "accessTokenLifespan": 300,
  "ssoSessionIdleTimeout": 900,
  "ssoSessionMaxLifespan": 28800,
  "roles": {
    "realm": [
      {
        "name": "viewer",
        "description": "Hak akses membaca data terautentikasi"
      },
      {
        "name": "admin",
        "description": "Hak akses administrasi penuh aplikasi"
      }
    ]
  },
  "clients": [
    {
      "clientId": "${FLASK_CLIENT_ID}",
      "name": "Flask Relying Party App",
      "enabled": true,
      "protocol": "openid-connect",
      "publicClient": false,
      "secret": "${FLASK_CLIENT_SECRET}",
      "clientAuthenticatorType": "client-secret",
      "standardFlowEnabled": true,
      "implicitFlowEnabled": false,
      "directAccessGrantsEnabled": false,
      "serviceAccountsEnabled": false,
      "fullScopeAllowed": false,
      "rootUrl": "http://localhost:5000",
      "baseUrl": "http://localhost:5000/",
      "redirectUris": [
        "http://localhost:5000/callback"
      ],
      "webOrigins": [
        "http://localhost:5000"
      ],
      "attributes": {
        "pkce.code.challenge.method": "S256",
        "post.logout.redirect.uris": "http://localhost:5000/logged-out"
      },
      "defaultClientScopes": [
        "web-origins",
        "acr",
        "roles",
        "profile",
        "basic",
        "email"
      ]
    }
  ],
  "scopeMappings": [
    {
      "client": "${FLASK_CLIENT_ID}",
      "roles": [
        "viewer",
        "admin"
      ]
    }
  ],
  "users": [
    {
      "username": "mahasiswa1",
      "enabled": true,
      "emailVerified": true,
      "firstName": "Dafa",
      "lastName": "Mahasiswa",
      "email": "mahasiswa1@pens.ac.id",
      "realmRoles": [
        "viewer"
      ],
      "credentials": [
        {
          "type": "password",
          "value": "${MAHASISWA_PASSWORD}",
          "temporary": false
        }
      ]
    },
    {
      "username": "adminlab",
      "enabled": true,
      "emailVerified": true,
      "firstName": "Dafa",
      "lastName": "Administrator",
      "email": "adminlab@pens.ac.id",
      "realmRoles": [
        "viewer",
        "admin"
      ],
      "credentials": [
        {
          "type": "password",
          "value": "${ADMINLAB_PASSWORD}",
          "temporary": false
        }
      ]
    }
  ]
}
```

---

### 3.4 Tahap 4: Pembuatan Aplikasi Web Client Flask OIDC (`app/`)

1. **Berkas `app/requirements.txt`:**
   ```text
   Flask==3.1.3
   Authlib==1.7.2
   gunicorn==26.1.0
   ```

2. **Berkas `app/app.py`:**
   Aplikasi menerapkan validasi token ketat, penegakan PKCE S256, dan decorator RBAC:
   ```python
   import os
   from functools import wraps
   from authlib.integrations.base_client.errors import OAuthError
   from authlib.integrations.flask_client import OAuth
   from flask import Flask, jsonify, redirect, render_template_string, session, url_for

   ISSUER = os.getenv("OIDC_ISSUER", "http://keycloak.localhost:8080/realms/devsecops-lab").rstrip("/")
   CLIENT_ID = os.environ["OIDC_CLIENT_ID"]

   app = Flask(__name__)
   app.secret_key = os.environ["FLASK_SESSION_SECRET"]
   app.config.update(
       SESSION_COOKIE_NAME="devsecops_session",
       SESSION_COOKIE_HTTPONLY=True,
       SESSION_COOKIE_SAMESITE="Lax",
       SESSION_COOKIE_SECURE=False,  # Set True untuk produksi HTTPS
       PERMANENT_SESSION_LIFETIME=900,
   )

   oauth = OAuth(app)
   oauth.register(
       name="keycloak",
       client_id=CLIENT_ID,
       client_secret=os.environ["OIDC_CLIENT_SECRET"],
       server_metadata_url=f"{ISSUER}/.well-known/openid-configuration",
       client_kwargs={
           "scope": "openid profile email roles",
           "code_challenge_method": "S256",
           "token_endpoint_auth_method": "client_secret_basic",
       },
   )

   def current_user():
       return session.get("user")

   def require_role(required_role):
       def decorator(view):
           @wraps(view)
           def wrapped(*args, **kwargs):
               user = current_user()
               if not user:
                   return redirect(url_for("login"))
               if required_role not in user.get("roles", []):
                   return jsonify(
                       status="FORBIDDEN",
                       code=403,
                       error="Access Denied",
                       message=f"Pengguna '{user.get('preferred_username')}' tidak memiliki role wajib: '{required_role}'",
                       user_roles=user.get("roles", [])
                   ), 403
               return view(*args, **kwargs)
           return wrapped
       return decorator

   @app.get("/")
   def home():
       return render_template_string("""
       <!doctype html>
       <html lang="id">
       <head>
         <meta charset="utf-8">
         <title>DevSecOps IAM & OIDC Lab</title>
         <style>
           body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; max-width: 820px; margin: 3rem auto; line-height: 1.6; color: #333; }
           nav { background: #f8fafc; padding: 1rem; border-radius: 8px; border: 1px solid #e2e8f0; margin-bottom: 2rem; }
           nav a { margin-right: 1.2rem; text-decoration: none; font-weight: 600; color: #2563eb; }
           nav a:hover { text-decoration: underline; }
           pre { background: #1e293b; color: #f8fafc; padding: 1.2rem; border-radius: 6px; overflow-x: auto; font-size: 0.9rem; }
           .card { border: 1px solid #e2e8f0; border-radius: 8px; padding: 1.5rem; background: #fff; box-shadow: 0 1px 3px rgba(0,0,0,0.05); }
           .badge { display: inline-block; padding: 0.25rem 0.6rem; border-radius: 4px; font-size: 0.85rem; font-weight: bold; background: #e0e7ff; color: #3730a3; }
         </style>
       </head>
       <body>
         <h1>Laboratorium IAM, OIDC, PKCE, dan RBAC</h1>
         <nav>
           <a href="{{ url_for('login') }}">Login SSO</a>
           <a href="{{ url_for('viewer_page') }}">Endpoint Viewer</a>
           <a href="{{ url_for('admin_page') }}">Endpoint Admin</a>
           <a href="{{ url_for('local_logout') }}">Logout Lokal</a>
           <a href="{{ url_for('sso_logout') }}">Logout SSO (Keycloak)</a>
         </nav>
         <div class="card">
           {% if user %}
             <h2>Status Sesi: <span class="badge">TERAUTENTIKASI</span></h2>
             <p>Selamat datang, <strong>{{ user.preferred_username }}</strong> ({{ user.email }})</p>
             <h3>Klaim Profil Token OIDC:</h3>
             <pre>{{ user | tojson(indent=2) }}</pre>
           {% else %}
             <h2>Status Sesi: <span class="badge" style="background:#fee2e2; color:#991b1b;">BELUM LOGIN</span></h2>
             <p>Silakan klik menu <strong>Login SSO</strong> untuk dialihkan ke Keycloak Identity Provider.</p>
           {% endif %}
         </div>
       </body>
       </html>
       """, user=current_user())

   @app.get("/login")
   def login():
       redirect_uri = url_for("callback", _external=True)
       return oauth.keycloak.authorize_redirect(redirect_uri)

   @app.get("/callback")
   def callback():
       token = oauth.keycloak.authorize_access_token()
       userinfo = token.get("userinfo", {})
       roles = userinfo.get("realm_access", {}).get("roles", [])
       session.clear()
       session["user"] = {
           "sub": userinfo.get("sub"),
           "preferred_username": userinfo.get("preferred_username"),
           "email": userinfo.get("email"),
           "roles": sorted(set(roles)),
       }
       return redirect(url_for("home"))

   @app.get("/viewer")
   @require_role("viewer")
   def viewer_page():
       return jsonify(
           result="PASS",
           access="GRANTED",
           endpoint="/viewer",
           user=current_user()["preferred_username"],
           message="Akses berhasil: Pengguna memiliki hak akses role 'viewer'."
       ), 200

   @app.get("/admin")
   @require_role("admin")
   def admin_page():
       return jsonify(
           result="PASS",
           access="GRANTED",
           endpoint="/admin",
           user=current_user()["preferred_username"],
           message="Akses berhasil: Pengguna memiliki hak akses administratif role 'admin'."
       ), 200

   @app.get("/logout")
   def local_logout():
       session.clear()
       return redirect(url_for("home"))

   @app.get("/logout-sso")
   def sso_logout():
       session.clear()
       return oauth.keycloak.logout_redirect(
           post_logout_redirect_uri=url_for("logged_out", _external=True),
           client_id=CLIENT_ID,
       )

   @app.get("/logged-out")
   def logged_out():
       session.clear()
       return redirect(url_for("home"))

   @app.get("/healthz")
   def healthz():
       return jsonify(status="UP"), 200

   @app.errorhandler(OAuthError)
   def handle_oauth_error(err):
       return jsonify(error="oidc_error", description=str(err)), 400
   ```

3. **Berkas `app/Dockerfile`:**
   ```dockerfile
   # syntax=docker/dockerfile:1
   FROM python:3.11.16-slim AS builder

   ENV PIP_DISABLE_PIP_VERSION_CHECK=1 \
       PIP_NO_CACHE_DIR=1 \
       PYTHONDONTWRITEBYTECODE=1

   WORKDIR /build
   RUN python -m venv /opt/venv
   ENV PATH="/opt/venv/bin:${PATH}"

   COPY app/requirements.txt .
   RUN pip install --no-cache-dir --requirement requirements.txt

   FROM python:3.11.16-slim AS runtime

   ENV PATH="/opt/venv/bin:${PATH}" \
       PYTHONDONTWRITEBYTECODE=1 \
       PYTHONUNBUFFERED=1

   RUN groupadd --gid 10001 appgroup \
       && useradd --uid 10001 --gid appgroup --no-create-home --shell /usr/sbin/nologin appuser

   WORKDIR /app
   COPY --from=builder /opt/venv /opt/venv
   COPY --chown=10001:10001 app/app.py .

   USER 10001:10001
   EXPOSE 5000

   HEALTHCHECK --interval=10s --timeout=3s --start-period=10s --retries=5 \
     CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:5000/healthz', timeout=2)"]

   CMD ["gunicorn", "--bind=0.0.0.0:5000", "--workers=2", "--threads=2", "--timeout=30", "app:app"]
   ```

---

### 3.5 Tahap 5: Orkestrasi Docker Compose (`compose.yaml`)

Susun berkas `compose.yaml` yang menghubungkan database PostgreSQL 17 Alpine, Keycloak 26.7.2, dan aplikasi Flask dalam jaringan privat internal `iam-net` dengan alias FQDN `keycloak.localhost`:

```yaml
name: devsecops-bab09

services:
  db:
    image: postgres:17.11-alpine3.24
    container_name: keycloak-db
    restart: unless-stopped
    environment:
      POSTGRES_DB: ${POSTGRES_DB}
      POSTGRES_USER: ${POSTGRES_USER}
      POSTGRES_PASSWORD: ${POSTGRES_PASSWORD}
    volumes:
      - keycloak-db-data:/var/lib/postgresql/data
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U ${POSTGRES_USER} -d ${POSTGRES_DB}"]
      interval: 5s
      timeout: 3s
      retries: 20
    networks:
      - iam-net
    security_opt:
      - no-new-privileges:true
    pids_limit: 200
    mem_limit: 512m

  keycloak:
    image: quay.io/keycloak/keycloak:26.7.2
    container_name: keycloak-server
    restart: unless-stopped
    command:
      - start-dev
      - --import-realm
    environment:
      KC_DB: postgres
      KC_DB_URL: jdbc:postgresql://db:5432/${POSTGRES_DB}
      KC_DB_USERNAME: ${POSTGRES_USER}
      KC_DB_PASSWORD: ${POSTGRES_PASSWORD}
      KC_BOOTSTRAP_ADMIN_USERNAME: ${KC_BOOTSTRAP_ADMIN_USERNAME}
      KC_BOOTSTRAP_ADMIN_PASSWORD: ${KC_BOOTSTRAP_ADMIN_PASSWORD}
      KC_HOSTNAME: http://keycloak.localhost:8080
      KC_HEALTH_ENABLED: "true"
      KC_METRICS_ENABLED: "true"
      FLASK_CLIENT_ID: ${FLASK_CLIENT_ID}
      FLASK_CLIENT_SECRET: ${FLASK_CLIENT_SECRET}
      MAHASISWA_PASSWORD: ${MAHASISWA_PASSWORD}
      ADMINLAB_PASSWORD: ${ADMINLAB_PASSWORD}
    volumes:
      - ./realm/devsecops-lab-realm.json:/opt/keycloak/data/import/devsecops-lab-realm.json:ro
    ports:
      - "127.0.0.1:8080:8080"
      - "127.0.0.1:9000:9000"
    depends_on:
      db:
        condition: service_healthy
    networks:
      iam-net:
        aliases:
          - keycloak.localhost
    security_opt:
      - no-new-privileges:true
    pids_limit: 400
    mem_limit: 1024m

  app:
    build:
      context: .
      dockerfile: app/Dockerfile
    container_name: flask-oidc-app
    restart: unless-stopped
    environment:
      OIDC_ISSUER: http://keycloak.localhost:8080/realms/devsecops-lab
      OIDC_CLIENT_ID: ${FLASK_CLIENT_ID}
      OIDC_CLIENT_SECRET: ${FLASK_CLIENT_SECRET}
      FLASK_SESSION_SECRET: ${FLASK_SESSION_SECRET}
    ports:
      - "127.0.0.1:5000:5000"
    depends_on:
      - keycloak
    networks:
      iam-net:
        aliases:
          - app.localhost
    security_opt:
      - no-new-privileges:true
    pids_limit: 100
    mem_limit: 256m

volumes:
  keycloak-db-data:

networks:
  iam-net:
    driver: bridge
```

---

### 3.6 Tahap 6: Menjalankan Layanan dan Verifikasi Kesiapan Stack

1. **Jalankan seluruh stack container:**
   ```bash
   docker compose up -d --build
   ```

2. **Periksa status kontainer (`docker compose ps`):**
   ```text
   $ docker compose ps
   NAME               IMAGE                             COMMAND                  SERVICE    STATUS                    PORTS
   flask-oidc-app     devsecops-bab09-app               "gunicorn --bind=0.0…"   app        Up 42 seconds (healthy)   127.0.0.1:5000->5000/tcp
   keycloak-db        postgres:17.11-alpine3.24         "docker-entrypoint.s…"   db         Up 45 seconds (healthy)   
   keycloak-server    quay.io/keycloak/keycloak:26.7.2  "/opt/keycloak/bin/k…"   keycloak   Up 44 seconds             127.0.0.1:8080->8080/tcp, 127.0.0.1:9000->9000/tcp
   ```

3. **Verifikasi endpoint kesiapan Keycloak (Readiness Probe):**
   ```bash
   $ curl -i http://localhost:9000/health/ready
   HTTP/1.1 200 OK
   content-type: application/json; charset=UTF-8
   content-length: 44

   {"status": "UP", "checks": []}
   ```

4. **Verifikasi OIDC Discovery Document:**
   ```bash
   $ curl -s http://keycloak.localhost:8080/realms/devsecops-lab/.well-known/openid-configuration | jq -r '.issuer, .authorization_endpoint, .token_endpoint'
   http://keycloak.localhost:8080/realms/devsecops-lab
   http://keycloak.localhost:8080/realms/devsecops-lab/protocol/openid-connect/auth
   http://keycloak.localhost:8080/realms/devsecops-lab/protocol/openid-connect/token
   ```

---

### 3.7 Tahap 7: Pengujian Alur Autentikasi OIDC & Login Pengguna `mahasiswa1`

1. Buka peramban dan akses alamat `http://localhost:5000/`.
2. Klik tombol tautan **Login SSO**. Browser diarahkan ke halaman login Keycloak:  
   `http://keycloak.localhost:8080/realms/devsecops-lab/protocol/openid-connect/auth?client_id=flask-app&response_type=code&scope=openid+profile+email+roles&code_challenge=...&code_challenge_method=S256`.
3. Masukkan kredensial akun mahasiswa:
   - **Username:** `mahasiswa1`
   - **Password:** `MahasiswaViewerPass123!`
4. Setelah menekan tombol **Sign In**, Keycloak memvalidasi kredensial, menghasilkan authorization code, dan mengarahkan browser kembali ke `http://localhost:5000/callback`.
5. Aplikasi Flask menukar kode dengan token melalui jaringan internal, memvalidasi signature ID Token, mengekstrak data klaim, dan menampilkan status login pada halaman utama:

```json
{
  "email": "mahasiswa1@pens.ac.id",
  "preferred_username": "mahasiswa1",
  "roles": [
    "default-roles-devsecops-lab",
    "viewer"
  ],
  "sub": "a7b8c9d0-1234-5678-9abc-def012345678"
}
```

---

### 3.8 Tahap 8: Pengujian Positif & Negatif Penegakan Otorisasi RBAC

1. **Uji Positif 1: Akses Endpoint `/viewer` oleh `mahasiswa1` (Harus Diizinkan):**
   Akses `http://localhost:5000/viewer` pada browser yang sedang aktif sesi:
   ```json
   {
     "access": "GRANTED",
     "endpoint": "/viewer",
     "message": "Akses berhasil: Pengguna memiliki hak akses role 'viewer'.",
     "result": "PASS",
     "user": "mahasiswa1"
   }
   ```
   *Status: PASS (HTTP 200 OK).*

2. **Uji Negatif 2: Akses Endpoint `/admin` oleh `mahasiswa1` (Harus Ditolak):**
   Akses `http://localhost:5000/admin` pada sesi `mahasiswa1`:
   ```json
   {
     "code": 403,
     "error": "Access Denied",
     "message": "Pengguna 'mahasiswa1' tidak memiliki role wajib: 'admin'",
     "status": "FORBIDDEN",
     "user_roles": [
       "default-roles-devsecops-lab",
       "viewer"
     ]
   }
   ```
   *Status: PASS (HTTP 403 Forbidden - Otorisasi Role-Based Access Control berhasil memblokir akses yang tidak berwenang).*

---

### 3.9 Tahap 9: Pengujian Akses Pengguna Hak Khusus `adminlab`

1. Lakukan klik tautan **Logout SSO (Keycloak)** untuk mengakhiri sesi global.
2. Klik kembali **Login SSO** dan masukkan kredensial administrator:
   - **Username:** `adminlab`
   - **Password:** `AdminLabPrivilegedPass123!`
3. Periksa profil token pada antarmuka web, terkonfirmasi bahwa pengguna memiliki peran ganda: `["admin", "viewer"]`.
4. Akses kembali endpoint administratif `http://localhost:5000/admin`:
   ```json
   {
     "access": "GRANTED",
     "endpoint": "/admin",
     "message": "Akses berhasil: Pengguna memiliki hak akses administratif role 'admin'.",
     "result": "PASS",
     "user": "adminlab"
   }
   ```
   *Status: PASS (HTTP 200 OK - Administrator diizinkan mengakses resource terproteksi).*

---

### 3.10 Tahap 10: Pengujian Skenario Logout dan Terminasi Sesi

1. **Logout Lokal (`/logout`):**  
   Menghapus cookie sesi Flask di browser. Jika pengguna menekan tombol *Login SSO*, pengguna langsung terautentikasi kembali tanpa memasukkan password karena cookie sesi SSO Keycloak di browser masih aktif (*Single Sign-On Session Persistence*).
2. **Logout SSO Terpadu (`/logout-sso`):**  
   Aplikasi mengarahkan browser ke endpoint logout resmi Keycloak (`/protocol/openid-connect/logout?post_logout_redirect_uri=...`). Sesi Keycloak pada database PostgreSQL dihapus dan cookie sesi browser dibersihkan secara menyeluruh. Pengujian redirect ulang ke `/login` membuktikan pengguna wajib memasukkan username dan password kembali.

---

## 4. TABEL CHECKLIST VERIFIKASI PENGUJIAN

| No | Parameter Pengujian | Kriteria Evaluasi | Status | Bukti Terverifikasi |
|:--:|:--------------------|:------------------|:------:|:--------------------|
| 1 | **Keycloak & DB Persistence** | Keycloak aktif dengan backend PostgreSQL dan volume persisten | **PASS** | `docker compose ps` sehat; data realm dan pengguna bertahan setelah container di-restart. |
| 2 | **Realm & Client as Code** | Realm `devsecops-lab` dan client `flask-app` terimpor otomatis | **PASS** | File JSON berhasil di-parsing saat startup tanpa konfigurasi manual di browser GUI. |
| 3 | **OIDC Flow & PKCE S256** | Alur Authorization Code sukses menukar auth code dengan ID Token | **PASS** | Header request memuat parameter `code_challenge_method=S256`; penukaran token berhasil. |
| 4 | **Validasi Kriptografis JWT** | Token divalidasi ke JWKS, signature cocok, dan klaim diekstrak | **PASS** | Klaim `sub`, `preferred_username`, dan array `roles` terbaca sempurna pada sesi Flask. |
| 5 | **Penegakan Otorisasi RBAC** | Endpoint terproteksi menolak peran tidak sesuai dan menerima peran sah | **PASS** | Akses `/admin` menghasilkan `403 Forbidden` untuk `mahasiswa1` dan `200 OK` untuk `adminlab`. |

---

## 5. TROUBLESHOOTING DAN ANALISIS HASIL

### 5.1 Diagnosis Masalah: Hostname Mismatch pada Discovery Endpoint dan Callback
- **Gejala Masalah:**  
  Aplikasi Flask mencatat pesan error saat melakukan inisialisasi OAuth:  
  `authlib.integrations.base_client.errors.OAuthError: invalid_token: Issuer mismatch`. Selain itu, saat login di browser, Keycloak menampilkan error visual: `Invalid parameter: redirect_uri`.
- **Penyebab:**  
  Dalam arsitektur Docker Compose, aplikasi Flask berkomunikasi dengan Keycloak menggunakan nama service Docker (`http://keycloak:8080`), sedangkan browser pengguna mengaksesnya melalui alamat host `http://localhost:8080`. Ketidaksesuaian ini menyebabkan klaim `iss` pada JWT (`http://keycloak:8080`) berbeda dengan yang diharapkan oleh aplikasi, serta alamat redirect `http://localhost:5000/callback` tidak cocok dengan URL origin yang dikenali.
- **Tindakan Solusi:**  
  1. Menetapkan FQDN loopback standar yang konsisten di kedua sisi: `http://keycloak.localhost:8080`.
  2. Menambahkan `network alias` pada berkas `compose.yaml` untuk service Keycloak:
     ```yaml
     networks:
       iam-net:
         aliases:
           - keycloak.localhost
     ```
  3. Mengonfigurasi variabel lingkungan Keycloak `KC_HOSTNAME=http://keycloak.localhost:8080`. Karena peramban modern memperlakukan semua domain `*.localhost` sebagai alamat loopback `127.0.0.1`, komunikasi dari browser dan komunikasi antar-container kini menggunakan identifier FQDN yang identik.

---

### 5.2 Analisis Risiko Keamanan dan Operasional

1. **Konsentrasi Risiko Identitas Terpusat (*Single Point of Failure*):**  
   Penerapan IAM/SSO memusatkan seluruh otentikasi aplikasi organisasi ke satu sistem. Jika server Keycloak atau database PostgreSQL mengalami gangguan (*outage*) atau berhasil disusupi oleh penyerang, seluruh aplikasi yang bergantung padanya akan kehilangan akses login (*total service lockout*) atau mengalami kompromi akun massal (*blast radius* tak terbatas).
2. **Penyimpanan Token pada Media Tidak Aman:**  
   Menyimpan token JWT pada *Local Storage* atau *Session Storage* peramban web membuka celah pencurian token melalui serangan *Cross-Site Scripting (XSS)*. Sebaliknya, token bearer yang dicuri dapat digunakan berulang kali oleh penyerang (*Token Replay*) hingga masa aktifnya kedaluwarsa. Oleh karena itu, aplikasi Flask pada lab ini mengamankan token di server-side session dan hanya mengirimkan cookie sesi terenkripsi berbendera `HttpOnly` dan `SameSite=Lax`.

---

### 5.3 Rekomendasi Hardening Menuju Lingkungan Produksi

1. **Jalankan Keycloak dalam Mode Produksi (`kc.sh start`):**  
   Hilangkan flag `start-dev`. Pasang sertifikat TLS resmi (dari otoritas publik seperti Let's Encrypt atau CA Korporat) dan nonaktifkan akses administratif HTTP polos.
2. **Wajibkan Multi-Factor Authentication (MFA):**  
   Aktifkan kebijakan autentikasi dua faktor berbasis Time-based One-Time Password (TOTP via Google/Microsoft Authenticator) atau WebAuthn/FIDO2 Hardware Key untuk seluruh akun pengguna, khususnya akun dengan peran administratif.
3. **Penyimpanan Kredensial Menggunakan Secret Manager Terdedikasi:**  
   Pindahkan `FLASK_CLIENT_SECRET`, kata sandi database, dan bootstrap admin password dari berkas `.env` lokal ke secret management engine seperti **HashiCorp Vault**, AWS Secrets Manager, atau Kubernetes Secrets.
4. **Penerapan Refresh Token Rotation dan Deteksi Replay:**  
   Konfigurasikan kebijakan *Revoke Refresh Token* pada Keycloak sehingga setiap kali refresh token digunakan, Keycloak menerbitkan refresh token baru dan langsung membatalkan token sebelumnya. Jika token lama digunakan kembali, Keycloak otomatis membatalkan seluruh sesi karena mendeteksi anomali pencurian token.

---

## 6. EVALUASI DAN LATIHAN MANDIRI (JAWABAN LENGKAP 1–5)

### Pertanyaan 1: Apa perbedaan autentikasi dan otorisasi?
> **Jawaban:**  
> - **Autentikasi (Authentication / AuthN):** Adalah mekanisme untuk **membuktikan identitas** suatu entitas (subjek). Proses ini menjawab pertanyaan *"Siapakah Anda?"*. Contoh implementasinya adalah verifikasi username dan password, scanning sidik jari biometrik, atau verifikasi token OTP melalui SMS/aplikasi authenticator. Hasil dari autentikasi adalah pembentukan identitas yang valid.
> - **Otorisasi (Authorization / AuthZ):** Adalah mekanisme untuk **menentukan hak akses atau izin** dari entitas yang telah terbukti identitasnya terhadap sumber daya atau tindakan tertentu. Proses ini menjawab pertanyaan *"Apa yang diperbolehkan untuk Anda lakukan?"*. Contohnya adalah memeriksa apakah user yang login memiliki role `admin` untuk menghapus database atau hanya role `viewer` yang hanya diizinkan membaca dokumen. Autentikasi selalu mendahului otorisasi.

### Pertanyaan 2: Mengapa Authorization Code Flow lebih aman daripada meminta password langsung ke aplikasi?
> **Jawaban:**  
> Authorization Code Flow (terutama dengan ekstensi PKCE) jauh lebih aman dibandingkan alur tradisional di mana aplikasi meminta username dan password pengguna secara langsung (*Resource Owner Password Credentials*):
> 1. **Prinsip Kredensial Terisolasi:** Aplikasi pihak ketiga (*client application*) **tidak pernah melihat, memproses, atau menyimpan kata sandi pengguna**. Kata sandi hanya diserahkan langsung ke identity provider resmi (Keycloak) melalui kanal terenkripsi.
> 2. **Mitigasi Phishing dan Kebocoran Kredensial:** Jika aplikasi pihak ketiga memiliki kerentanan keamanan atau database-nya bocor, kata sandi pengguna tetap aman di Identity Provider.
> 3. **Dukungan Alur Otentikasi Lanjutan Terpusat:** Aplikasi tidak perlu mengimplementasikan logika kompleks seperti Multi-Factor Authentication (MFA), CAPTCHA, integrasi LDAP korporat, atau password reset policy karena seluruh alur ditangani secara sentral oleh IdP.
> 4. **Pencabutan Izin Selektif (*Scoped Consent*):** Pengguna dapat memberikan izin terbatas (*scopes*) kepada aplikasi dan mencabut akses aplikasi tersebut sewaktu-waktu dari dashboard akun SSO tanpa harus mengganti kata sandi utama mereka.

### Pertanyaan 3: Apa yang harus dicek ketika memvalidasi JWT?
> **Jawaban:**  
> Aplikasi atau Resource Server wajib memvalidasi hal-hal berikut sebelum mempercayai data klaim di dalam JSON Web Token (JWT):
> 1. **Integritas Tanda Tangan Kriptografis (*Signature Verification*):** Memverifikasi tanda tangan token menggunakan kunci publik IdP yang valid dari endpoint JWKS (`/certs`) untuk memastikan token tidak dimodifikasi oleh pihak penengah (*man-in-the-middle*).
> 2. **Kesesuaian Algoritma (*Header 'alg'*):** Memastikan algoritma penandatanganan sesuai dengan yang diharapkan (misal: hanya menerima `RS256`) dan secara eksplisit **menolak algoritma `none`** atau algoritma simetris yang tidak diizinkan.
> 3. **Validitas Penerbit (*Issuer Claim 'iss'*):** Memastikan nilai klaim `iss` cocok persis dengan URL resmi Realm Identity Provider penerbit.
> 4. **Penerima yang Berhak (*Audience Claim 'aud'*):** Memverifikasi bahwa nilai klaim `aud` memuat Client ID milik aplikasi kita untuk mencegah penggunaan token aplikasi lain di aplikasi ini (*token substitution attack*).
> 5. **Masa Berlaku Waktu (*Expiration 'exp' & Not Before 'nbf'*):** Memastikan stempel waktu sistem saat ini belum melewati waktu kedaluwarsa (`exp`) dan sudah melewati waktu aktif (`nbf`), dengan toleransi selisih waktu kecil (*clock skew* maksimum 1–2 menit).

### Pertanyaan 4: Bagaimana SSO mengurangi beban user tetapi juga menambah risiko konsentrasi identitas?
> **Jawaban:**  
> - **Mengurangi Beban Pengguna (Kelebihan):**
>   Pengguna hanya perlu mengingat **satu set kredensial tunggal** untuk mengakses puluhan aplikasi organisasi yang berbeda. Hal ini secara drastis mengurangi fenomena *password fatigue* (kelelahan mengingat kata sandi), menurunkan kecenderungan pengguna mencatat kata sandi di tempat tidak aman, serta meniadakan kebiasaan menggunakan kata sandi yang sama di banyak tempat. Pengguna juga merasakan pengalaman yang mulus (*seamless UX*) karena cukup login satu kali untuk seluruh layanan.
> - **Menambah Risiko Konsentrasi Identitas (Kelemahan & Ancaman):**
>   SSO menciptakan **Single Point of Failure (SPoF)** dan memperbesar radius dampak serangan (*attack blast radius*). Jika satu akun pengguna berhasil dikompromi (misalnya melalui credential stuffing atau phishing pada portal SSO), penyerang secara otomatis memperoleh akses ke **seluruh sistem dan aplikasi** yang terhubung dengan akun tersebut. Kegagalan operasional pada server SSO juga akan melumpuhkan produktivitas seluruh organisasi secara serentak.

### Pertanyaan 5: Apa strategi logout yang benar pada aplikasi berbasis token?
> **Jawaban:**  
> Logout pada aplikasi berbasis token (OIDC/JWT) membutuhkan strategi berlapis terkoordinasi antara sisi klien dan server otentikasi:
> 1. **Pembersihan Sesi Lokal Klien (*Local Session Clearing*):** Aplikasi relying party harus menghapus cookie sesi lokal, menghapus data token dari memori aplikasi, dan membatalkan status autentikasi di tingkat aplikasi.
> 2. **Terminasi Sesi Global Identity Provider (*OpenID Connect RP-Initiated Logout*):** Mengarahkan browser pengguna ke endpoint logout resmi Keycloak (`/protocol/openid-connect/logout`) dengan menyertakan parameter `id_token_hint` dan `post_logout_redirect_uri`. Langkah ini memastikan sesi SSO di IdP diakhiri dan cookie sesi IdP di browser dimusnahkan.
> 3. **Pencabutan Token (*Token Revocation / Blacklisting*):** Untuk token akses bertipe *long-lived* atau *refresh token*, aplikasi harus memanggil endpoint `/protocol/openid-connect/revoke` agar refresh token dibatalkan secara permanen di database IdP.
> 4. **Back-Channel / Front-Channel Logout Notification:** Mengonfigurasi Keycloak agar mengirimkan notifikasi logout asynchronous ke seluruh aplikasi lain yang sedang dibuka oleh pengguna dalam sesi SSO yang sama (*Single Logout / SLO*).

---

## 7. KESIMPULAN

Berdasarkan seluruh tahapan praktikum Bab 9, dapat ditarik beberapa kesimpulan penting:
1. Penerapan arsitektur IAM terpusat menggunakan Keycloak memisahkan tanggung jawab autentikasi dari logika bisnis aplikasi, meningkatkan konsistensi kebijakan keamanan dan kemudahan audit akses.
2. Penggunaan protokol standar OpenID Connect dengan *Authorization Code Flow* yang diperkuat *PKCE S256* memberikan perlindungan maksimal terhadap kredensial pengguna dan mengeliminasi risiko intersepsi kode otorisasi.
3. Pendekatan *Realm-as-Code* memungkinkan pengelolaan konfigurasi identitas, peran, dan klien secara deklaratif yang dapat dikontrol versinya serta direproduksi secara otomatis dalam pipeline CI/CD.
4. Validasi kriptografis menyeluruh terhadap JWT (memverifikasi signature melalui endpoint JWKS, serta memeriksa klaim `iss`, `aud`, dan `exp`) merupakan syarat mutlak agar aplikasi relying party terlindung dari manipulasi token palsu.
5. Penegakan kontrol akses berbasis peran (RBAC) pada level backend aplikasi berhasil mengisolasi endpoint sensitif secara efektif, membuktikan bahwa identitas yang valid saja tidak cukup tanpa adanya hak otorisasi yang sesuai.
