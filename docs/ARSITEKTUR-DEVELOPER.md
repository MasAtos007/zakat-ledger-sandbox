# Arsitektur dan Onboarding Developer `zakat-ledger`

Untuk engineer smart contract, backend, dan frontend. Sidra Chain, `chainId: 97453`. Desember 2026.

> **Status: SANDBOX.** Belum diaudit. `MultisigZakat.sol` belum diuji dengan test suite. Jangan dipakai untuk dana zakat nyata.

## 1. Prinsip Inti

- **Ledger-only.** Tanpa token ERC-20 dan tanpa DEX. Uang berada di rekening bank lembaga; kontrak hanya mencatat dan menegakkan aturan.
- **Nominal** adalah `uint256` rupiah bulat. `1500000` berarti Rp 1.500.000, bukan skala `1e18`.
- **Transaksi legacy:** `--legacy` (Foundry) atau `{ type: 0 }` (`ethers` v6).
- **Kompilasi:** Solidity `0.8.24`, `evm_version = "paris"`, optimizer 200 runs.
- **Dependensi:** `OpenZeppelin/openzeppelin-contracts@v5.0.2`, `foundry-rs/forge-std@v1.9.4`.

```js
const host = "sidrachain" + ".com";
const RPC = "https://" + ["node", host].join(".");
const EXPLORER = "https://" + ["ledger", host].join(".");
// EXPLORER + "/tx/" + hash   |   EXPLORER + "/address/" + address
```

`.env` harus berisi `RPC_URL` ke host `node`. Fallback di `deploy-termux.sh` dan `verify-deploy.sh` masih `sidrachain.com` tanpa `node`, jadi jangan mengandalkannya.

### Kontrak sandbox (blok awal `39152107`)

| Kontrak | Alamat |
|---|---|
| `MustahiqRegistry` | `0xf55Af5a4BF03c96b9a1Eb69e63F0f99cc3614acc` |
| `ZakatLedgerVault` | `0xf93A89e8f03c24cc5aaF07E0B965EF274E719aFF` |
| `ZakatDisbursementLog` | `0x31AC51494E83b05F0D5Ba76cAfbdc2f78cF56B27` |

## 2. Modul, Peran, dan Tata Kelola

### 2.1 Interaksi kontrak

```text
  Pemilik (EOA pengurus)          Pemilik lain (EOA, tidak tumpang tindih)
          |                                   |
  [MultisigZakat ADMIN]             [MultisigZakat PENCAIR]
          | DEFAULT_ADMIN_ROLE                | DISTRIBUTOR_ROLE
          v                                   v
  +-------------------+   hasRole   +------------------------+
  | MustahiqRegistry  |<------------| ZakatDisbursementLog   |
  | peran + mustahik  |<------------| pencairan, vendor,     |
  +-------------------+  isEligible | batas, audit           |
          ^                         +------------------------+
          | hasRole                      | debit()
  +-------------------+                  | programExists()
  | ZakatLedgerVault  |<-----------------+ totalBalanceIDR()
  | program, saldo    |
  +-------------------+
          ^ recordZakat
  Backend bridge (BRIDGE_RECORDER_ROLE)
```

`MustahiqRegistry` adalah satu-satunya sumber peran. Vault dan Log membacanya lewat `accessRegistry`. `debit()` hanya dapat dipanggil oleh `disbursementLog`.

### 2.2 Peran

`_grantRole` menolak alamat nol dan alamat yang sudah memegang peran lain (`RoleConflict`).

| Peran | Nilai | Pemegang di produksi | Kemampuan utama |
|---|---|---|---|
| `DEFAULT_ADMIN_ROLE` | `0x0000000000000000000000000000000000000000000000000000000000000000` | `MultisigZakat` Admin | peran, program, batas, vendor, pause |
| `VERIFIER_ROLE` | `keccak256("VERIFIER_ROLE")` | EOA petugas | data mustahik |
| `BRIDGE_RECORDER_ROLE` | `keccak256("BRIDGE_RECORDER_ROLE")` | kunci backend (KMS/HSM) | `recordZakat` |
| `DISTRIBUTOR_ROLE` | `keccak256("DISTRIBUTOR_ROLE")` | `MultisigZakat` Pencair | pencairan |
| `AUDITOR_ROLE` | `keccak256("AUDITOR_ROLE")` | EOA auditor | rekonsiliasi, catatan |

"Wajib multisig" untuk admin dan pencair adalah kebijakan. Skrip deploy hanya memeriksa bahwa alamatnya berisi kode (`code.length > 0`), dan `grantRole` tidak memeriksanya sama sekali.

**Pemilik bukan pemegang peran.** Peran diberikan ke alamat kontrak `MultisigZakat`. EOA pemilik tidak diberi peran di Registry.

**Perpindahan admin** memakai `AccessControlDefaultAdminRules` (`grantRole` untuk admin akan revert):

1. Admin lama: `beginDefaultAdminTransfer(multisig)`.
2. Tunggu `604800` detik (7 hari).
3. Admin baru: `acceptDefaultAdminTransfer()`, diajukan dan dieksekusi lewat multisig.

Langkah ini hanya untuk memindahkan admin kontrak yang sudah ada. Deploy bersih cukup mengisi alamat multisig di constructor.

### 2.3 Fungsi per peran

**Verifikator**

- `registerMustahiq` dan `updateMustahiq` boleh menyimpan draf `surveyVerified = false`; draf tidak pernah eligible.
- `updateMustahiq` hanya untuk yang masih aktif.
- `reinstateMustahiq` hanya untuk yang dicabut dan wajib `surveyVerified = true`.
- `revokeMustahiq` tetap bisa saat pause.
- `isEligible = active && surveyVerified && validUntil >= block.timestamp`.

**Bridge**

```solidity
recordZakat(bytes32 programId, uint256 amountIDR, bytes32 receiptId)
amil = amountIDR * maxAmilBps / 10_000;   // dibulatkan ke bawah
net  = amountIDR - amil;                  // sisa pecahan untuk program
```

Pada `1250` bps: amil 12,5%, program 87,5%. `MAX_AMIL_BPS` = 1250.

**Pencair**

- `disburseToMustahiq` membutuhkan `isEligible`. Kategori `Amil` memotong `amilAllocatedIDR`; kategori lain memotong `programBalanceIDR`.
- `disburseToVendor` membutuhkan vendor aktif pada program tersebut.
- Batas per transaksi `maxDisbursementIDR` (contoh `50000000`) dan batas harian gabungan `dailyLimitIDR` (contoh `200000000`).
- Hari = `block.timestamp / 1 days` (UTC), reset 07.00 WIB. Yang dihitung adalah waktu **eksekusi** multisig, bukan waktu pengajuan.

**Auditor**

- `logBankReconciliation(bankBalanceIDR, statementHash)` membandingkan dengan `vault.totalBalanceIDR()` dan memancarkan `BankReconciled`. Tidak mengubah saldo.
- `logAuditNote(refId, noteHash)` memancarkan `AuditFlagged`.
- Keduanya tetap bisa saat pause.

**Admin** (selain peran dan pause)

- `createProgram`, serta `setDisbursementLog` yang hanya bisa sekali.
- Pola `propose` / `cancel` / `execute` dengan timelock untuk `MaxAmilBps`, `MaxDisbursement`, `DailyLimit`, dan `Vendor`. Menurunkan batas juga menunggu timelock.
- `revokeVendor` berlaku instan.

### 2.4 `MultisigZakat.sol`

```solidity
constructor(address[] memory owners_, uint256 threshold_)   // >= 2 pemilik, 2 <= threshold <= jumlah
submitTransaction(to, value, data) returns (txId)           // konfirmasi pengusul otomatis dihitung
confirmTransaction(txId) / revokeConfirmation(txId)
executeTransaction(txId)                                    // confirmations >= threshold
```

- `executeTransaction` menandai `executed` sebelum `call`, memakai kunci `locked`, dan meneruskan revert asli dari tujuan. Bila gagal, seluruh transaksi batal sehingga usulan dapat dicoba lagi.
- `replaceOwner`, `addOwner`, `removeOwner`, `changeThreshold` bersifat `onlySelf`.
- Keempatnya menetapkan `staleBefore = _txs.length`. Semua usulan lama yang belum dieksekusi **hangus** dan harus diajukan ulang, termasuk antrean pencairan.
- `replaceOwner` hanya menolong bila kunci bocor masih di bawah kuorum dan pemilik bersih masih memenuhi kuorum.
- Tidak ada batch. Tiap panggilan adalah satu usulan.

## 3. Integrasi Backend, Privasi, dan Frontend

### 3.1 Pseudonimisasi NIK (UU PDP)

Dilarang mengirim NIK polos atau `keccak256(NIK)` tanpa kunci: ruang NIK cukup kecil untuk ditebak.

```js
const crypto = require("node:crypto");

const masterKey = Buffer.from(process.env.MASTER_HMAC_KEY || "", "hex");
if (masterKey.length !== 32) throw new Error("MASTER_HMAC_KEY harus 32 byte (64 hex)");

function beneficiaryIdHash(rawNik) {
  const nik = String(rawNik).replace(/[\s.-]/g, "");
  if (!/^\d{16}$/.test(nik)) throw new Error("NIK harus 16 digit angka");
  return "0x" + crypto.createHmac("sha256", masterKey)
    .update("MUSTAHIK:" + nik, "utf8")
    .digest("hex");                       // bytes32
}
```

NIK diperlakukan sebagai string, jangan `Number` (presisi hilang). Jangan mencatat NIK atau kunci di log. Hash ini tetap data pseudonim; hash, asnaf, nominal, dan waktu terbaca publik secara permanen.

### 3.2 Enum `Asnaf`

`0` Fakir, `1` Miskin, `2` Amil, `3` Mualaf, `4` Riqab, `5` Gharimin, `6` Fisabilillah, `7` Ibnu Sabil. Vendor tidak boleh `2` (`InvalidVendorCategory`).

### 3.3 Idempotency

ID harus deterministik dari identitas transaksi bank, bukan dari waktu atau angka acak.

```js
const { ethers } = require("ethers");
const receiptId   = ethers.id(`QRIS:${penyedia}:${nomorMutasi}`);
const bankRefHash = ethers.id(`OUT:${kodeBank}:${nomorReferensi}`);
```

- Bakukan format (huruf besar/kecil, spasi, awalan) sebelum produksi.
- Sebelum retry, cek `processedReceipts(receiptId)` atau `usedBankRefHash(bankRefHash)`.
- Bila transaksi masih tertunda, jangan membuat yang baru dengan nonce lain; pantau hash-nya.
- Perlakukan `DuplicateReceipt` / `DuplicateBankRef` sebagai "sudah tercatat", lalu cocokkan nominalnya dari event. Nominal yang berbeda harus memicu peringatan.

### 3.4 Custom error

| Error | Asal | Penanganan |
|---|---|---|
| `AccessControlUnauthorizedAccount(address,bytes32)` | Registry | signer atau peran salah |
| `Unauthorized(address,bytes32)` | Vault, Log | sama; error ini berbeda dari milik Registry |
| `RoleConflict(address)` | Registry | pakai alamat lain |
| `SurveyNotVerified()` | Registry (reinstate) | selesaikan survei |
| `MustahiqInactive` / `MustahiqStillActive` | Registry | pilih fungsi yang tepat |
| `NotEligible(bytes32)` | Log | cek status dan masa berlaku |
| `DuplicateReceipt` / `DuplicateBankRef` | Vault / Log | jangan kirim ulang |
| `UnknownProgram`, `InsufficientBalance` | Vault, Log | cek program dan saldo |
| `LimitExceeded` / `DailyLimitExceeded` | Log | tahan, eskalasi |
| `TimelockNotElapsed(uint64 eta)` | Vault, Log | jadwalkan setelah `eta` |
| `InvalidVendorCategory()` | Log | ganti kategori |
| `AccessControlEnforcedDefaultAdminDelay(uint48)` | Registry | masa serah terima admin belum lewat |
| `EnforcedPause()` | semua | sistem sedang dijeda |

Dekode memakai ABI artefak (`iface.parseError(data)`). Lakukan `staticCall` sebelum mengirim.

### 3.5 Event untuk indexer

`ZakatRecorded`, `AmilShareAllocated`, `ProgramCreated` (Vault); `ZakatDisbursed`, `BankReconciled`, `AuditFlagged`, `VendorProposed`, `VendorUpdated` (Log); `MustahiqRegistered`, `MustahiqUpdated`, `MustahiqReinstated`, `MustahiqRevoked`, `RoleGranted`, `RoleRevoked` (Registry).

### 3.6 Halaman statis (`ethers` v6 CDN, tanpa build tool)

| Berkas | Fungsi | Catatan |
|---|---|---|
| `cek-zakat.html` | Baca saja untuk publik dan auditor | `eth_getLogs` per 5.000 blok dari blok deploy; cakupan bawaan 50.000 blok terakhir |
| `admin-zakat.html` | Operasional per peran dan penyusun calldata | formulir hanya tampil bila signer memegang peran |
| `multisig-zakat.html` | Deploy, usulan, dekode, persetujuan, eksekusi, `replaceOwner` | alamat tiga kontrak tertanam di konstanta `ADDR`; ubah untuk deploy baru |
| `deploy-zakat.html` | Deploy tiga kontrak dari artefak | alternatif skrip Foundry |

Tidak satu pun halaman boleh menyimpan private key di `localStorage`, `sessionStorage`, cookie, atau URL.

## 4. Build, Deploy, Verifikasi

### 4.1 Setup

```bash
forge install OpenZeppelin/openzeppelin-contracts@v5.0.2 foundry-rs/forge-std@v1.9.4
cp .env.example .env          # isi alamat publik saja, tanpa private key
cast wallet import deployer --interactive
forge build && forge test
```

### 4.2 Workaround Termux ARM64

Bila Foundry tidak dapat menjalankan `solc` native, pakai `solcjs` lewat wrapper.

```bash
mkdir -p ~/solc-arm && cd ~/solc-arm && npm init -y && npm install solc@0.8.24
cat > solc-wrapper <<'EOF'
#!/usr/bin/env node
const solc = require("solc");
if (process.argv.includes("--version")) {
  console.log("solc, the solidity compiler commandline interface");
  console.log("Version: " + solc.version().replace(".Emscripten.clang", ".Linux.g++"));
  process.exit(0);
}
let input = "";
process.stdin.on("data", d => input += d)
  .on("end", () => process.stdout.write(solc.compile(input)));
EOF
chmod +x solc-wrapper && termux-fix-shebang solc-wrapper
export FOUNDRY_SOLC="$HOME/solc-arm/solc-wrapper"
```

Ini wrapper rujukan. Bandingkan dengan wrapper yang sudah berjalan di mesin Anda, dan pastikan `metadata` artefak menunjukkan `0.8.24`, `paris`, 200 runs.

### 4.3 Urutan deploy

Vault membutuhkan alamat Registry di constructor, sehingga **Registry selalu pertama**.

| Urutan | Kontrak | Argumen constructor |
|---:|---|---|
| 0 | dua `MultisigZakat` (produksi) | `owners_`, `threshold_` |
| 1 | `MustahiqRegistry` | `delay, admin, verifier, address(0), distributor, auditor` |
| 2 | `ZakatLedgerVault` | `registry, delay, amilBps` |
| 3 | `ZakatDisbursementLog` | `registry, vault, delay, limit, dailyLimit` |

```bash
bash deploy-termux.sh --dry-run
bash deploy-termux.sh --broadcast
```

Bila broadcast terputus, **jangan deploy ulang**. Gunakan `forge script ... --resume`, lalu `bash deploy-termux.sh --ringkasan`. Skrip menolak admin atau distributor EOA kecuali `ALLOW_EOA_MULTISIG=true` (hanya untuk uji).

### 4.4 Penguncian dan pembukaan bridge

1. `ADMIN_MULTISIG` mengeksekusi `vault.setDisbursementLog(dlog)`. Cocokkan `dlog` dengan teliti, karena tidak bisa diulang. Skrip melakukannya otomatis hanya bila deployer adalah admin.
2. Jalankan `bash verify-deploy.sh`. Wajib **7 `LULUS`**:
   - `vault.disbursementLog` = Log
   - `dlog.vault` = Vault
   - `vault.accessRegistry` = Registry
   - `dlog.accessRegistry` = Registry
   - `maxDisbursementIDR` sesuai `.env`
   - `dailyLimitIDR` sesuai `.env`
   - `BRIDGE_RECORDER_ROLE` belum aktif
3. Baru ajukan `registry.grantRole(keccak256("BRIDGE_RECORDER_ROLE"), bridge)` dari multisig admin.
4. `createProgram`, lalu uji satu setoran.

Skrip tidak memeriksa porsi amil, peran lain, atau daftar pemilik multisig. Periksa secara terpisah.

### 4.5 Darurat

```text
pause()   : Vault -> DisbursementLog -> Registry
unpause() : Registry -> DisbursementLog -> Vault
```

Dengan multisig, ini berarti tiga usulan yang masing-masing perlu kuorum. Siapkan penanda tangan siaga dan latih waktunya. `revokeRole`, `revokeMustahiq`, `revokeVendor`, `cancel*`, rekonsiliasi, dan catatan audit tetap bisa saat pause. Kunci peran bocor: `revokeRole` dulu.

## 5. Backlog Wajib Sebelum Produksi

| No | Pekerjaan | Kriteria selesai |
|---:|---|---|
| 1 | Tambah `bool surveyVerified` pada event `MustahiqRegistered`, `Updated`, `Reinstated` | test diperbarui; ABI `cek-zakat.html` ikut diubah karena topic hash berubah |
| 2 | Mode baca saja penyusun calldata di `admin-zakat.html` | formulir bisa disusun untuk peran yang dipegang multisig tanpa memegang peran |
| 3 | `admin-zakat.html`: kenali `Unauthorized`, hapus opsi `grantRole` untuk admin, ID mustahik hanya `0x` + 64 hex | diuji terhadap revert nyata |
| 4 | Test `MultisigZakat` | kuorum, konfirmasi ganda, reentrancy, `onlySelf`, usulan hangus, penerusan revert |
| 5 | Alamat kontrak dan blok awal dapat dikonfigurasi di semua halaman | tidak ada alamat sandbox di build produksi |
| 6 | Deploy bersih dengan kunci baru dan dua `MultisigZakat` terpisah (Admin, Pencair) | pemilik tidak tumpang tindih; `ALLOW_EOA_MULTISIG=false` |
| 7 | Audit independen atas empat kontrak | temuan ditutup |
| 8 | Sajikan `ethers` dari server sendiri atau pakai SRI | tidak ada skrip pihak ketiga tanpa verifikasi |

Kunci apa pun yang pernah tampil di chat, log, atau tiket dianggap bocor dan tidak boleh dipakai lagi.
