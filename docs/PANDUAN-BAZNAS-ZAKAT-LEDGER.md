# Panduan Buku Besar Zakat `zakat-ledger`

**Untuk pengurus BAZNAS/LAZ, tim operasional, tim IT, dan auditor internal**
Jaringan: Sidra Chain (`chainId: 97453`). Versi dokumen: Desember 2026.

> **Status saat ini: SANDBOX.** Sistem belum boleh dipakai untuk dana zakat nyata. Dokumen ini disusun dari spesifikasi fungsi kontrak dan kedua halaman web, bukan dari audit kode kontrak. Perilaku kontrak yang dijelaskan di sini harus dibuktikan lewat uji sandbox dan audit independen sebelum produksi.

## Daftar Isi

1. Ringkasan Eksekutif
2. Panduan `admin-zakat.html` untuk 5 Peran
3. SOP Implementasi di Lapangan
4. Tanggap Darurat dan Keamanan Produksi
- Lampiran: istilah

---

## 1. Ringkasan Eksekutif

### 1.1 Masalah yang diselesaikan

| Masalah | Yang dibantu oleh buku besar |
|---|---|
| Catatan setoran dan penyaluran bisa diubah belakangan | Catatan hanya bisa ditambah (*append-only*), tidak bisa dihapus |
| Satu orang menguasai seluruh proses | Tiap peran dipisahkan dan diperiksa otomatis |
| Struk atau bukti bank dicatat dua kali | Kontrak menolak ID yang sudah pernah dipakai |
| Penyaluran ke penerima yang belum disurvei | Kontrak menolak penerima yang tidak layak |
| Publik sulit memeriksa | Dasbor publik dapat dibuka tanpa dompet |

Buku besar **tidak** membuktikan bahwa data yang dimasukkan benar. Survei lapangan, mutasi bank, dan audit manusia tetap diperlukan.

### 1.2 Mengapa tanpa token kripto

Sistem ini **ledger-only**: tidak ada token ERC-20, tidak ada DEX, dan tidak ada jual beli aset kripto.

- Uang rupiah tetap disimpan dan ditransfer lewat rekening resmi lembaga (BSI atau bank syariah mitra).
- Blockchain hanya mencatat angka dan menjaga aturan.
- Dana zakat tidak terpapar gejolak harga aset kripto.
- Pengurus, muzakki, dan mustahik tidak perlu memegang koin. Petugas yang mengirim transaksi tetap memerlukan dompet, dan mungkin saldo SDA untuk biaya jaringan.

**"Saldo" di sistem ini adalah angka catatan, bukan uang di blockchain.**

### 1.3 Prinsip arsitektur

**a. Privasi data pribadi (UU No. 27 Tahun 2022 tentang PDP)**

| Disimpan terenkripsi di server lembaga (dalam negeri) | Masuk ke blockchain |
|---|---|
| Nama, alamat, NIK 16 digit | `beneficiaryIdHash` = `HMAC-SHA256(MASTER_HMAC_KEY, "MUSTAHIK:" + NIK)` |
| Foto rumah, berkas survei | `verificationHash` = hash bundel berkas survei |
| Kunci `MASTER_HMAC_KEY` | Golongan asnaf, masa berlaku, status survei |

- **Dilarang keras** memakai NIK polos atau `keccak256(NIK)` tanpa kunci rahasia. Jumlah kemungkinan NIK terbatas sehingga bisa ditebak satu per satu.
- Hash HMAC adalah **nama samaran**, bukan penghapusan identitas. Perlakukan tetap sebagai data yang perlu dilindungi.
- Data di blockchain tidak bisa dihapus. Penasihat hukum perlu menilai dampaknya terhadap hak subjek data, termasuk pencatatan golongan asnaf secara publik.

**b. Satu alamat = satu peran.** Tidak ada orang atau dompet yang merangkap peran. Satu orang juga tidak boleh memegang dua dompet dengan peran berbeda. Kontrak hanya dapat memeriksa alamat, sehingga aturan per orang harus dijaga lewat SK penugasan.

**c. Dua aplikasi web statis yang terpisah**

| Aplikasi | Pengguna | Sifat |
|---|---|---|
| `cek-zakat.html` | Publik dan auditor | 100% hanya membaca, tanpa dompet, tanpa kunci privat |
| `admin-zakat.html` | Petugas internal | Hanya menampilkan 1 tab sesuai peran; mode Dompet Browser/Multisig (produksi) dan Uji Sandbox di memori RAM (pelatihan) |

`cek-zakat.html` menampilkan tiga angka utama (total saldo tercatat, saldo program aktif, status audit bank terakhir) dan empat menu: lacak bukti setor, lihat penyaluran, cek status penerima, serta laporan auditor.

### 1.4 Pembagian tugas

| Pihak | Tugas | Yang tidak boleh dilakukan |
|---|---|---|
| Bank | Menyimpan dan mentransfer rupiah, menerbitkan mutasi | Menentukan kelayakan mustahik |
| Amil lapangan | Survei, verifikasi, input data sesuai peran | Merangkap verifikator dan pencair |
| Auditor | Mencocokkan bank dengan buku besar, menandai anomali | Mencatat setoran atau mencairkan |
| `MustahiqRegistry` | Peran akses, daftar dan kelayakan mustahik | Menyimpan identitas asli |
| `ZakatLedgerVault` | Program, pencatatan setoran, pemisahan hak amil, saldo | Memegang uang |
| `ZakatDisbursementLog` | Pencairan, vendor, batas nominal, catatan audit dan rekonsiliasi | Mentransfer dana bank |

### 1.5 Diagram alur

```text
 MUZAKKI
    | QRIS / Virtual Account / transfer  Rp 1.000.000
    v
 REKENING BANK LEMBAGA  <--------------------------------+
    | mutasi masuk                                       |
    v                                                    |
 BRIDGE RECORDER --> recordZakat (Vault)                 |
    |                                                    |
    +--> Saldo neto program   Rp 875.000                 |
    +--> Kantong hak amil     Rp 125.000 (12,5%)         |
                                                         |
 VERIFIER --> mustahik terdaftar dan lolos survei        |
    |                                                    |
    v                                                    |
 BANK mentransfer -----------------------------> uang keluar
    |
    v
 DISTRIBUTOR --> disburseToMustahiq (DisbursementLog)
    +--> Miskin  Rp 500.000  (dari saldo program)
    +--> Amil    Rp 125.000  (dari kantong amil)
    |
    v
 AUDITOR: rekening koran vs saldo buku besar
    +--> logBankReconciliation  -->  Cocok / Selisih
```

### 1.6 Contoh angka

| Langkah | Saldo program | Kantong amil | Total buku besar |
|---|---:|---:|---:|
| Setoran bruto Rp 1.000.000 | Rp 875.000 | Rp 125.000 | Rp 1.000.000 |
| Cair ke golongan Miskin Rp 500.000 | Rp 375.000 | Rp 125.000 | Rp 500.000 |
| Cair ke golongan Amil Rp 125.000 | Rp 375.000 | Rp 0 | **Rp 375.000** |

Saldo rekening yang cocok pada akhir contoh ini adalah Rp 375.000, dengan anggapan rekening hanya berisi dana zakat tersebut dan tidak ada biaya atau bagi hasil bank.

---

## 2. Panduan `admin-zakat.html`

### 2.1 Persiapan login (semua peran)

1. Pakai perangkat dinas yang terkunci dan diperbarui. Jangan memakai komputer umum.
2. Buka salinan resmi `admin-zakat.html` dari tim IT. Sebagian ekstensi dompet tidak aktif pada file lokal (`file://`), jadi tim IT sebaiknya menyajikannya lewat server internal.
3. Pastikan alamat kontrak di **Pengaturan jaringan dan kontrak** sama dengan daftar resmi. RPC bawaan `https://sidrachain.com`; bila gagal terhubung, tekan **Pakai node.sidrachain.com**.
4. Pilih mode:
   - **Dompet Browser** untuk produksi. Jaringan harus Sidra Chain (97453).
   - **Uji Sandbox** hanya untuk pelatihan. Kunci uji tidak disimpan ke penyimpanan browser. **Jangan pernah memasukkan kunci produksi.**
5. Tekan **Hubungkan**. Hanya satu tab yang terbuka sesuai peran.

| Yang muncul | Artinya | Tindakan |
|---|---|---|
| Satu tab | Peran dikenali | Lanjut bekerja |
| "Alamat ini belum memiliki peran operasional" | Belum diberi peran | Kunci sesi, hubungi admin |
| "Konflik peran" | Memegang lebih dari satu peran | Hentikan pekerjaan, lapor admin |

Sebelum mengirim, periksa jendela konfirmasi: nama fungsi, alamat kontrak, dan nominal. Tunggu pesan **berhasil di blok ...** pada riwayat sesi. Status "terkirim" belum berarti berhasil.

> **Kewajiban setiap selesai bekerja atau meninggalkan meja:** klik **Kunci & Hapus Sesi** di bagian atas, lalu kunci juga dompet browser. Tombol di halaman tidak mengunci ekstensi dompet.

### 2.2 Aturan mengisi kolom ID dan hash (wajib dibaca)

Panel memperlakukan isian seperti ini:

- Jika berbentuk `0x` diikuti tepat 64 karakter heksadesimal, nilainya dipakai apa adanya.
- **Selain itu**, teksnya di-hash otomatis (`ethers.id`).

Akibatnya:

- Hash HMAC **wajib diawali `0x`**. Tanpa `0x`, panel meng-hash ulang dan menghasilkan ID yang berbeda.
- **Jangan pernah mengetik NIK di panel.** NIK akan berubah menjadi hash tanpa kunci yang mudah ditebak dan tercatat permanen.
- Huruf besar/kecil pada label berpengaruh: `Program-A` berbeda dengan `program-a`.

Nominal diisi dalam rupiah bulat, misalnya `1500000` atau `1.500.000`, tanpa "Rp" dan tanpa koma.

### 2.3 Peran 1: Verifikator (`VERIFIER_ROLE`)

**Persiapan:** berkas survei lengkap, hash mustahik dan hash berkas dari server.

| Kolom | Isi |
|---|---|
| ID mustahiq | `beneficiaryIdHash` dari server |
| Golongan asnaf | Sesuai tabel di bawah |
| Hash/referensi verifikasi | `verificationHash` bundel berkas |
| Berlaku sampai | Hari ini atau sesudahnya |
| Survei sudah diverifikasi | Centang hanya bila survei benar-benar lolos |

| Kode | Asnaf | Keterangan singkat |
|---:|---|---|
| 0 | Fakir | Hampir tidak punya harta atau penghasilan |
| 1 | Miskin | Berpenghasilan tetapi tidak mencukupi kebutuhan |
| 2 | Amil | Pengelola zakat |
| 3 | Mualaf | Orang yang baru atau perlu dikuatkan keislamannya |
| 4 | Riqab | Pembebasan dari perbudakan atau belenggu, sesuai ketetapan syariah lembaga |
| 5 | Gharimin | Terlilit utang untuk kebutuhan yang dibenarkan |
| 6 | Fisabilillah | Perjuangan di jalan Allah |
| 7 | Ibnu Sabil | Musafir yang kehabisan bekal |

Kriteria resmi tiap golongan mengikuti ketetapan Dewan Syariah lembaga.

**Empat tindakan:**

1. **Daftarkan (`registerMustahiq`)**
   - Draf: `surveyVerified = false`. Data tercatat tetapi **belum bisa menerima**.
   - Lolos survei: `surveyVerified = true`. Penerima dapat menjadi layak selama aktif dan belum kedaluwarsa.
2. **Perbarui (`updateMustahiq`)**: untuk mengubah golongan, berkas, masa berlaku, atau menaikkan draf menjadi lolos survei. Isi **semua** kolom, karena nilai lama digantikan.
3. **Aktifkan kembali (`reinstateMustahiq`)**: untuk yang pernah dicabut. `surveyVerified` wajib `true`, artinya perlu verifikasi ulang.
4. **Cabut (`revokeMustahiq`)**: cukup ID. Dokumentasikan alasannya di server internal.

### 2.4 Peran 2: Pencatat Setoran (`BRIDGE_RECORDER_ROLE`)

**Persiapan:** pastikan uang **sudah masuk** di mutasi bank, bukan hanya dari tangkapan layar muzakki.

**`recordZakat(programId, amountIDR, receiptId)`**

| Kolom | Isi |
|---|---|
| ID program | Program yang sudah dibuat admin |
| Nominal | Jumlah **bruto** sesuai mutasi bank |
| ID bukti setor | Nomor referensi unik transaksi bank atau QRIS |

- Pratinjau menampilkan perkiraan neto program dan hak amil. Pembulatan akhir mengikuti kontrak.
- **Struk ganda** ditolak dengan `DuplicateReceipt`. Jangan mengakalinya dengan menambah huruf atau spasi, karena setoran akan tercatat dua kali. Periksa dulu lewat menu "Lacak bukti setor saya".
- Format nomor struk harus baku. Jangan memakai nomor telepon, nama, atau data pribadi.
- Salah nominal tidak bisa dihapus. Laporkan ke auditor (lihat 4.4).

**Cara kerja otomatis di produksi (rancangan yang disarankan, perlu dibangun tim IT):**

1. Server menerima notifikasi resmi dari bank atau penyedia QRIS dan memeriksa tanda tangannya.
2. Server mencocokkan dengan mutasi, lalu menentukan program.
3. Server mengecek apakah `receiptId` sudah tercatat.
4. Server menandatangani `recordZakat` dengan kunci khusus peran ini yang disimpan di HSM atau layanan pengelola kunci, sebagai transaksi legacy (`type: 0`).
5. Kegagalan masuk antrean coba ulang dengan `receiptId` yang sama, disertai peringatan ke petugas.
6. Petugas membandingkan jumlah mutasi dan jumlah catatan setiap hari.

### 2.5 Peran 3: Pencair (`DISTRIBUTOR_ROLE`)

**Persiapan:** daftar pencairan yang disetujui, saldo program cukup, dan bukti transfer bank.

| Fungsi | Untuk | Kolom |
|---|---|---|
| `disburseToMustahiq` | Penerima perorangan | ID program, ID mustahiq, nominal, referensi bank |
| `disburseToVendor` | Penyedia barang/jasa untuk mustahik (misalnya sekolah atau rumah sakit) | ID program, ID vendor, nominal, referensi bank |

**Syarat:**

- Mustahik harus layak (`isEligible`): aktif, survei lolos, dan belum kedaluwarsa. Cek lewat menu "Cek status penerima".
- Vendor harus sudah diaktifkan admin untuk program tersebut melalui masa tunggu 7 hari.
- **Batas per transaksi** (`maxDisbursementIDR`), contoh Rp 50.000.000.
- **Batas harian gabungan** semua program (`dailyLimitIDR`), contoh Rp 200.000.000. Hari dihitung UTC, sehingga **reset pukul 07.00 WIB** (08.00 WITA, 09.00 WIT).
- Referensi bank harus unik (`DuplicateBankRef`).

Angka batas di atas hanya contoh. Nilai yang berlaku tampil di `cek-zakat.html`.

Memecah satu pencairan besar menjadi beberapa transaksi untuk menghindari batas per transaksi harus dilarang dalam SOP dan diperiksa auditor.

Hak amil dicairkan dengan `disburseToMustahiq` kepada penerima yang terdaftar dengan golongan `2: Amil`.

### 2.6 Peran 4: Auditor (`AUDITOR_ROLE`)

**`logBankReconciliation(bankBalanceIDR, statementHash)`**

1. Ambil rekening koran resmi pada waktu pisah batas (*cut-off*) yang disepakati.
2. Isi saldo bank.
3. Tekan **Bandingkan dengan saldo vault**.
4. Jika selisih, telusuri dahulu: setoran belum dicatat, transfer dalam proses, biaya bank, atau bagi hasil.
5. Isi `statementHash`: SHA-256 berkas rekening koran, ditulis dengan awalan `0x`.
6. Kirim transaksi. Hasil tercatat permanen.

| Lencana | Arti | Tindakan |
|---|---|---|
| **Cocok** (hijau) | Saldo bank sama dengan buku besar saat dicatat | Arsipkan |
| **Selisih** (merah) | Tidak sama | Buat catatan audit dan investigasi |

"Cocok" hanya membandingkan total. Kesalahan yang saling menutupi tetap mungkin, jadi lakukan uji petik per transaksi.

**`logAuditNote(refId, noteHash)`** menandai selisih atau transaksi anomali. Riwayat blockchain tidak dapat dihapus, sehingga koreksi dilakukan dengan **menambah catatan**.

- `refId`: ID struk, referensi bank, atau ID lain yang diperiksa. Jika berasal dari tabel riwayat, gunakan hash lengkap, bukan versi yang dipersingkat.
- `noteHash`: hash dokumen berita acara. Dokumennya disimpan di server internal.

### 2.7 Peran 5: Admin (`DEFAULT_ADMIN_ROLE`)

**Tindakan langsung:**

- `createProgram(programId)`: membuat program. Catat nama program dan ejaan persisnya.
- `grantRole` / `revokeRole`: berlaku **instan** untuk 4 peran operasional. Pilih peran dari daftar dan periksa alamat dua orang.
- `setDisbursementLog`: menautkan Vault ke kontrak pencairan. Lakukan hanya saat pemasangan atau penggantian resmi.

**Antrean timelock 7 hari (604.800 detik):**

| Perubahan | Usulkan | Batalkan | Eksekusi |
|---|---|---|---|
| Porsi amil | `proposeMaxAmilBps` | `cancelMaxAmilBps` | `executeMaxAmilBps` |
| Batas per transaksi | `proposeMaxDisbursement` | `cancelMaxDisbursement` | `executeMaxDisbursement` |
| Batas harian | `proposeDailyLimit` | `cancelDailyLimit` | `executeDailyLimit` |
| Aktivasi vendor | `proposeVendor` | `cancelVendor` | `executeVendor` |

- Usulan **tidak berlaku otomatis**. Setelah 7 hari, admin harus mengeksekusi. Terlalu cepat menghasilkan `TimelockNotElapsed`.
- Porsi amil ditulis dalam bps: 100 bps = 1%, dan 1.250 bps = 12,5%.
- Vendor **tidak boleh** berkategori `2: Amil`.
- `revokeVendor` mencabut vendor yang sudah aktif.
- Masa tunggu dipakai pengurus dan auditor untuk meninjau, lalu membatalkan bila tidak sah.

**Salin Calldata dan multisig (misalnya 3-of-5):**

1. Isi formulir, tekan **Salin Calldata**.
2. Buat usulan transaksi di aplikasi multisig: alamat tujuan sesuai kontrak, `value` 0, data hasil salinan.
3. Tiap penanda tangan **mendekode dan memeriksa** isinya, bukan hanya percaya pada pengirim.
4. Setelah 3 dari 5 setuju, transaksi dieksekusi.

> **Keterbatasan panel saat ini:** formulir hanya tampil bila alamat yang terhubung memegang peran. Jika peran dipegang kontrak multisig, alamat pribadi anggotanya tidak melihat formulir. Sebelum produksi, pilih salah satu: hubungkan multisig sebagai signer (bila dompetnya mendukung), atau tambahkan mode baca saja untuk menyusun calldata. Ketersediaan layanan multisig di Sidra Chain juga harus dipastikan.

### 2.8 Arti pesan error umum

| Error | Arti | Yang dilakukan |
|---|---|---|
| `AccessControlUnauthorizedAccount` | Akun tidak berperan untuk aksi ini | Periksa akun dompet |
| `RoleConflict` | Alamat akan memegang dua peran | Gunakan alamat lain |
| `SurveyNotVerified` | Survei belum diverifikasi | Selesaikan survei |
| `MustahiqInactive` | Mustahik tidak aktif | Aktifkan kembali setelah verifikasi |
| `MustahiqStillActive` | Masih aktif | Gunakan Perbarui |
| `NotEligible` | Penerima tidak memenuhi syarat | Cek status dan masa berlaku |
| `DuplicateReceipt` | Struk sudah tercatat | Jangan kirim ulang |
| `DuplicateBankRef` | Referensi bank sudah dipakai | Periksa riwayat pencairan |
| `LimitExceeded` | Melebihi batas per transaksi | Ikuti prosedur persetujuan |
| `DailyLimitExceeded` | Batas harian habis | Tunggu setelah 07.00 WIB |
| `TimelockNotElapsed` | Belum 7 hari | Tunggu |
| `InvalidVendorCategory` | Kategori vendor dilarang | Ganti kategori |

Bila muncul "error tak dikenal" dengan kode selector, simpan tangkapan layarnya dan kirim ke tim IT. Jangan mencoba berulang tanpa mengetahui sebabnya.

---

## 3. SOP Implementasi di Lapangan

### 3.1 Survei sampai pendaftaran

| No | Langkah | Pelaksana | Bukti |
|---:|---|---|---|
| 1 | Terima permohonan dan persetujuan pemrosesan data | Amil lapangan | Formulir persetujuan |
| 2 | Survei rumah tangga: kondisi rumah, penghasilan, tanggungan, utang | Amil lapangan | Berita acara, foto |
| 3 | Periksa NIK dan cegah pendaftaran ganda | Server | Log pemeriksaan |
| 4 | Simpan berkas terenkripsi di server dalam negeri | Server | Catatan akses |
| 5 | Tinjau kelayakan | Komite | Keputusan tertulis |
| 6 | Buat `beneficiaryIdHash` dan `verificationHash` | Server | ID berkas internal |
| 7 | Daftarkan di panel | Verifikator | Hash transaksi |

Akses berkas dibatasi per petugas, dicatat, dan memiliki jadwal retensi.

### 3.2 Membuat hash

```js
const crypto = require("crypto");

// MASTER_HMAC_KEY: 32 byte acak (64 karakter hex), diambil dari pengelola kunci
const key = Buffer.from(process.env.MASTER_HMAC_KEY, "hex");
if (key.length !== 32) throw new Error("MASTER_HMAC_KEY harus 32 byte");

function beneficiaryIdHash(nik) {
  if (!/^\d{16}$/.test(nik)) throw new Error("NIK harus 16 digit");
  return "0x" + crypto.createHmac("sha256", key)
    .update("MUSTAHIK:" + nik, "utf8").digest("hex");
}
```

`verificationHash` dibuat dari bundel berkas yang susunannya dibakukan (misalnya SHA-256 atas daftar berkas beserta hash masing-masing), ditulis dengan awalan `0x`.

### 3.3 Mencadangkan `MASTER_HMAC_KEY`

Kunci yang **hilang** membuat lembaga tidak bisa menghasilkan kembali ID yang sama. Kunci yang **berubah** membuat orang yang sama tampak sebagai penerima baru. Kunci yang **bocor** memungkinkan penebakan NIK.

1. Buat sekali dengan pembangkit acak yang aman.
2. Simpan di HSM atau pengelola kunci, tidak di kode, email, chat, atau blockchain.
3. Buat cadangan terpecah (misalnya 3 dari 5 bagian) yang dipegang pejabat berbeda di lokasi berbeda.
4. Uji pemulihan secara berkala, minimal setahun sekali, dengan berita acara.
5. Jangan memutar (mengganti) kunci tanpa rencana migrasi yang disetujui.

### 3.4 Penerimaan zakat

1. Muzakki membayar lewat QRIS, Virtual Account, atau transfer ke rekening zakat resmi.
2. Bank mengonfirmasi dana masuk.
3. Setoran dicatat dengan `recordZakat` (server otomatis atau petugas).
4. Muzakki menerima nomor struk dan tautan `cek-zakat.html`.
5. Muzakki memilih **Lacak bukti setor saya** untuk melihat bruto, neto, hak amil, dan tautan transaksi. Bila struk lama berada di luar cakupan log, ubah cakupan menjadi `0`.

### 3.5 Penyaluran

**Ke mustahik:**

1. Susun dan setujui daftar penerima.
2. Cek kelayakan **sebelum** transfer bank.
3. Cek batas per transaksi, batas harian, dan saldo program.
4. Petugas bank mentransfer dan menyimpan bukti.
5. Pencair mencatat dengan `disburseToMustahiq`.

**Ke vendor:**

1. Verifikasi legalitas vendor dan rekeningnya.
2. Admin mengusulkan vendor, menunggu 7 hari, lalu mengeksekusi.
3. Terima tagihan dan daftar mustahik yang dilayani.
4. Transfer lewat bank, lalu catat dengan `disburseToVendor`.

Karena transfer bank mendahului pencatatan, kontrak **tidak dapat menghentikan** transfer yang keliru. Pemeriksaan sebelum transfer wajib dilakukan. Bila pencatatan ditolak setelah uang keluar, segera buat berita acara dan beri tahu auditor.

### 3.6 Jadwal rekonsiliasi

| Jadwal | Kegiatan | Penanggung jawab |
|---|---|---|
| Harian | Cocokkan mutasi masuk dan keluar per transaksi dengan buku besar | Tim keuangan |
| Harian | `logBankReconciliation` pada cut-off tetap | Auditor |
| Mingguan | Tinjau catatan audit terbuka, usulan timelock, dan pemegang peran | Auditor dan admin |
| Bulanan | Rekonsiliasi penuh, uji petik penerima, laporan ke pengurus | Auditor internal |
| Tahunan | Audit eksternal keuangan, syariah, dan keamanan; uji pemulihan kunci | Pengurus |

---

## 4. Tanggap Darurat dan Keamanan Produksi

### 4.1 Jeda dan pemulihan

```text
pause()    : 1. ZakatLedgerVault -> 2. ZakatDisbursementLog -> 3. MustahiqRegistry
unpause()  : 1. MustahiqRegistry -> 2. ZakatDisbursementLog -> 3. ZakatLedgerVault
```

1. Tetapkan insiden dan pimpinan penanganan.
2. Jeda sesuai urutan, pastikan tiap transaksi berhasil.
3. **Tahan juga transfer bank dari sisi lembaga.** `pause()` tidak membekukan rekening.
4. Investigasi, perbaiki, dokumentasikan.
5. Buka jeda sesuai urutan setelah disetujui pengurus.

Tim IT harus membuktikan di sandbox fungsi mana yang tetap berjalan saat jeda, terutama `revokeRole`.

### 4.2 Kebocoran kunci peran

1. **`revokeRole` segera** pada alamat yang dicurigai (instan).
2. Jeda sistem bila sudah ada transaksi tidak sah.
3. Buat kunci baru di perangkat bersih.
4. **`grantRole`** ke alamat baru.
5. **Audit semua event sejak waktu dugaan kebocoran**, termasuk `RoleGranted` dan `RoleRevoked`.
6. Periksa mutasi bank, mustahik baru atau berubah, serta usulan timelock yang tertunda. Batalkan atau cabut yang tidak sah.
7. Beri `logAuditNote` pada transaksi bermasalah dan penuhi kewajiban pelaporan sesuai UU PDP bila data pribadi terdampak.

Bila yang bocor adalah kunci **admin**, penyerang dapat mengubah peran. Karena itu admin produksi harus multisig.

### 4.3 Syarat pindah dari sandbox ke produksi

**Kontrak sandbox saat ini (blok awal `39152107`):**

| Kontrak | Alamat |
|---|---|
| `MustahiqRegistry` | `0xf55Af5a4BF03c96b9a1Eb69e63F0f99cc3614acc` |
| `ZakatLedgerVault` | `0xf93A89e8f03c24cc5aaF07E0B965EF274E719aFF` |
| `ZakatDisbursementLog` | `0x31AC51494E83b05F0D5Ba76cAfbdc2f78cF56B27` |

**Daftar wajib:**

- [ ] Deploy ulang kontrak; alamat sandbox tidak dipakai di produksi.
- [ ] Siapkan 5 alamat peran baru (Admin, Verifikator, Pencatat, Pencair, Auditor) yang tidak pernah tampil di chat, email, atau tiket. Kuncinya dibuat di perangkat aman.
- [ ] Admin dan Pencair memakai multisig; alur panel untuk multisig sudah diuji.
- [ ] Event `MustahiqRegistered`, `MustahiqUpdated`, dan `MustahiqReinstated` ditambah `bool surveyVerified`.
- [ ] ABI event di `cek-zakat.html` diperbarui mengikuti perubahan tersebut.
- [ ] Alamat kontrak dan `DEPLOY_BLOCK` baru dipasang di kedua halaman.
- [ ] Audit kontrak independen selesai dan temuan ditutup.
- [ ] Seluruh alur dan semua pesan error diuji di sandbox, termasuk jeda darurat.
- [ ] Endpoint RPC produksi dikonfirmasi dan diuji.
- [ ] Pustaka `ethers` disimpan di server internal atau diverifikasi dengan SRI.
- [ ] Cadangan `MASTER_HMAC_KEY` teruji.
- [ ] Penilaian dampak perlindungan data dan opini Dewan Syariah tersedia.
- [ ] Petugas terlatih, SK peran terbit, uji coba paralel dengan pembukuan lama berhasil.

### 4.4 Keterbatasan desain yang perlu diputuskan pengurus

| Persoalan | Penjelasan | Pilihan | Saran |
|---|---|---|---|
| **Salah nominal input** | Tidak ada fungsi ubah atau hapus. `logAuditNote` hanya menandai, **tidak mengoreksi saldo**, sehingga rekonsiliasi dapat terus menunjukkan selisih. | (a) Daftar koreksi resmi di luar rantai; (b) tambahkan fungsi koreksi dengan dua persetujuan sebelum produksi | (b), diaudit |
| **Biaya operasional amil ke vendor** | Vendor berkategori Amil dilarang, sehingga belanja operasional ke pihak ketiga tidak punya jalur khusus. | (a) Cairkan ke penerima Amil, lalu dibukukan internal; (b) buat fungsi beban operasional dengan batas; (c) danai dari sumber non-zakat | Minta keputusan Dewan Syariah; jangan mengakali kategori vendor |
| **Batas harian UTC** | Reset pukul 07.00 WIB. Pencairan pukul 06.00 dan 08.00 WIB pada tanggal yang sama masuk hari batas berbeda. | (a) Terima dan atur jam kerja pencairan setelah 07.00; (b) ubah perhitungan ke WIB | (a) untuk tahap awal |

**Keputusan yang diminta dari pengurus:**

1. Cara koreksi kesalahan pencatatan.
2. Perlakuan biaya operasional amil.
3. Penerimaan batas harian berbasis UTC.
4. Penunjukan pemegang peran, anggota multisig, dan penjaga bagian kunci HMAC.

---

## Lampiran: Istilah

| Istilah | Arti sederhana |
|---|---|
| Blockchain | Buku catatan bersama yang hanya bisa ditambah |
| Smart contract | Program di blockchain yang menegakkan aturan |
| Hash | Sidik jari digital dari sebuah data |
| HMAC | Hash yang memerlukan kunci rahasia |
| `bytes32` | Nilai 32 byte, ditulis `0x` + 64 karakter |
| Timelock | Masa tunggu wajib sebelum perubahan berlaku |
| Multisig | Dompet yang memerlukan beberapa persetujuan |
| Calldata | Isi perintah transaksi dalam bentuk kode |
