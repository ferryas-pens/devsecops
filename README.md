
# Materi Ajar — DevOps (DevSecOps Terintegrasi)

Program Studi D4 Teknik Informatika — Politeknik Elektronika Negeri Surabaya (PENS).

Materi praktikum bersumber dari buku ajar **"Buku Tutorial DevSecOps Praktis Berbasis Docker" (Bab 1–17)**, dipecah menjadi satu berkas Markdown per bab. Isi tiap bab identik dengan naskah asli; berkas ini hanya memisahkan per bab dan menautkannya.

## Identitas Mata Kuliah

| Butir | Nilai |
| --- | --- |
| Nama mata kuliah | DevOps |
| Bobot | 3 SKS (T = 1, P = 2) — *asumsi, sesuaikan dengan kurikulum prodi* |
| Semester | 6 — *asumsi, sesuaikan* |
| Rumpun | Keilmuan Inti (Rekayasa Perangkat Lunak) — *asumsi, sesuaikan* |
| Struktur | 16 minggu; UTS pada Minggu 8; UAS pada Minggu 16 |

> Catatan lingkup: mata kuliah diminta bernama "DevOps", tetapi materi sumber adalah DevSecOps. Materi ini disusun sebagai **DevOps dengan keamanan terintegrasi (shift-left)**, sehingga secara praktik setara dengan DevSecOps. Jika dikehendaki DevOps murni, bab keamanan mendalam (Bab 11–16) dapat dipangkas.

## Deskripsi Singkat

Mata kuliah DevOps membekali mahasiswa dengan kemampuan merancang, membangun, dan mengoperasikan alur pengiriman perangkat lunak (software delivery) yang otomatis, andal, teramati, dan aman menggunakan pendekatan kontainerisasi berbasis Docker. Perkuliahan diawali dengan fondasi budaya dan proses DevOps/DevSecOps sebagai sistem sosio-teknis serta evolusi SDLC; dilanjutkan dengan kontainerisasi aplikasi dan layanan (web, basis data), jaringan dan penyimpanan container, orkestrasi dengan Compose, observability (centralized logging dan monitoring metrics), keamanan container (hardening, secret, image scanning) dan Identity & Access Management; kemudian pembangunan pipeline CI/CD sebagai code beserta secure build, signing, SBOM, dan provenance; serta praktik keamanan shift-left (threat modeling, SAST, SCA/SBOM) dan shift-right (DAST, policy-as-code, runtime security, respons insiden). Pembelajaran berbasis praktikum dan proyek (project-based), berpuncak pada penyusunan platform web terkontainerisasi yang aman dan teramati yang dievaluasi pada UAS.

## Mata Kuliah Prasyarat

Disarankan: Sistem Operasi / Praktikum Sistem Operasi; Konsep Jaringan; Metodologi Agile / Pengembangan Perangkat Lunak. *(sesuaikan dengan struktur kurikulum prodi)*

## Daftar Laporan Praktikum dan Tugas

Daftar laporan praktikum dan tugas pada folder [Rahadyan Danang S.P. - 3126640054](./cheatsheets/).

| Bab | Judul | Minggu |
| --- | --- | --- |
| 1 | [Fondasi Teoretis dan Kerangka Kerja DevSecOps](./cheatsheets/laporan-praktikum-bab-01-devsecops.md) | 1 |
| 2 | [Konsep Container dan Instalasi Docker](./cheatsheets/laporan-praktikum-bab-02-devsecops.md) | 2 |
| 3 | [Docker Network, Volume, Bind Mount, tmpfs, dan Compose](./cheatsheets/laporan-praktikum-bab-03-devsecops.md) | 3 |
| 4 | [Web Service Container: Apache, Nginx, Reverse Proxy, dan TLS](./cheatsheets/laporan-praktikum-bab-04-devsecops.md) | 4 |
| 5 | [Database Service di Docker: PostgreSQL](./cheatsheets/laporan-praktikum-bab-05-devsecops.md) | 5 |
| 6 | [Centralized Logging dengan Fluent Bit dan PostgreSQL](./cheatsheets/laporan-praktikum-bab-06-devsecops.md) | 6 |
| 6 (PMB) | Studi Kasus Bab 06 PMB | 6 |
| 7 | [Monitoring Resource dengan Prometheus, cAdvisor, Node Exporter, dan Grafana](./cheatsheets/laporan-praktikum-bab-07-devsecops.md) | 7 |
| 8 | [Docker Security: Hardening, Secrets, Trivy, dan Private Registry](./cheatsheets/laporan-praktikum-bab-08-devsecops.md) | 9 |
| UTS | [Proyek UTS Kelompok 4: Axon Sales Dashboard](./cheatsheets/UTSDEVOPSKEL4.md) | 8 |

## Struktur 16 Minggu (ringkas)

- Minggu 1–7 — fondasi, kontainerisasi, layanan, observability (Bab 1–7).
- Minggu 8 — UTS: produk stack multi-container yang teramati + demo (sintesis Minggu 1–7).
- Minggu 9–11 — keamanan container, IAM, CI/CD (Bab 8–10).
- Minggu 12–14 — secure build/signing, keamanan shift-left, DAST/policy/runtime (Bab 14, 11–13, 15–16).
- Minggu 15 — proyek terpadu (Bab 17).
- Minggu 16 — UAS: proyek platform terpadu (dokumen + demo + presentasi).

## Cara Pakai dan Catatan Aset

- Berkas bab memakai referensi gambar relatif `assets/gambar-XX.png`. **Pertahankan seluruh berkas dalam satu folder bersama folder `assets/`.** Jika berkas `.md` dipindah keluar dari folder ini, tautan gambar akan putus.
- Total 19 gambar berada di `assets/`.
- Untuk pemakaian di LMS/GitHub, unggah folder ini secara utuh (termasuk `assets/`).

## Sumber dan Verifikasi

- Sumber materi: buku ajar "Buku Tutorial DevSecOps Praktis Berbasis Docker" (Bab 1–17). *Lengkapi identitas penulis, tahun, penerbit/repositori resmi.*
- Identitas mata kuliah yang ditandai *asumsi* (SKS, semester, rumpun) perlu disesuaikan dengan Kurikulum prodi yang ditetapkan.
- Dokumen RPS terpisah (`RPS_DevOps.docx`) memuat CPL/CPMK/Sub-CPMK, matriks OBE, rencana mingguan, sistem penilaian, dan rubrik.
