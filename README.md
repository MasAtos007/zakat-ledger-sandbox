# zakat-ledger (sandbox)

**STATUS: SANDBOX (belum diaudit, bukan untuk dana zakat nyata)**

Buku besar audit zakat di Sidra Chain (`chainId: 97453`).

## Konsep: ledger-only rupiah

Tidak ada token ERC-20 dan tidak ada DEX. Uang rupiah tetap berada di rekening bank lembaga. Kontrak hanya mencatat angka (`uint256` rupiah bulat) dan menegakkan aturan: kelayakan mustahik, batas pencairan, dan pemisahan peran (satu alamat satu peran).

## Peta folder

| Lokasi | Isi |
|---|---|
| `src/` | `MustahiqRegistry`, `ZakatLedgerVault`, `ZakatDisbursementLog`, `MultisigZakat` |
| `script/` | Skrip deploy tiga kontrak (tidak men-deploy `MultisigZakat`) |
| `test/` | Test unit dan invariant untuk tiga kontrak (`MultisigZakat.t.sol` tersedia di root; pindahkan ke `test/` saat menjalankan `forge test`) |
| `deployments/` | Alamat kontrak sandbox |
| `docs/` | Halaman publik (`index.html`) dan dokumentasi |
| `tools-internal/` | Panel admin, multisig, deploy (`admin-zakat.html`, `multisig-zakat.html`, `deploy-zakat.html`), dan 4 artefak kompilasi JSON (`MustahiqRegistry.json`, `ZakatLedgerVault.json`, `ZakatDisbursementLog.json`, `MultisigZakat.json`). Jalankan lokal |

## Menjalankan

```bash
forge install OpenZeppelin/openzeppelin-contracts@v5.0.2 foundry-rs/forge-std@v1.9.4
forge build && forge test
cp .env.example .env   # isi alamat publik saja, tanpa private key
bash deploy-termux.sh --dry-run
```

`deploy-termux.sh --broadcast` menolak berjalan selama `deployments/sidra-97453.json` ada. Pindahkan file itu hanya bila memang ingin deploy baru.

Alat internal:

```bash
cd tools-internal && python -m http.server 8000 --bind 127.0.0.1
```

## Urutan Deploy Produksi (4 Langkah)

1. **Siapkan dua kontrak `MultisigZakat` terpisah** (`ADMIN_MULTISIG` dan `DISTRIBUTOR_MULTISIG`, pemilik tidak tumpang tindih), lalu isi alamat publik keduanya beserta 3 alamat peran lain ke `.env` (`ALLOW_EOA_MULTISIG=false`, `RPC_URL=https://sidrachain.com`, transaksi legacy `--legacy`).
2. **Deploy 3 kontrak inti** (`MustahiqRegistry` → `ZakatLedgerVault` → `ZakatDisbursementLog`): pindahkan atau ganti nama `deployments/sidra-97453.json` lama bila ada, lalu jalankan `bash deploy-termux.sh --dry-run` diikuti `bash deploy-termux.sh --broadcast` (`BRIDGE_RECORDER_ROLE` sengaja masih kosong `address(0)`).
3. **Kunci tautan dan verifikasi:** eksekusi `ZakatLedgerVault.setDisbursementLog(dlog)` dari `ADMIN_MULTISIG` (hanya bisa sekali), lalu jalankan `bash verify-deploy.sh` dan pastikan seluruh **7 pemeriksaan mencetak `LULUS`**.
4. **Aktifkan bridge dan program pertama:** dari `ADMIN_MULTISIG`, panggil `MustahiqRegistry.grantRole(keccak256("BRIDGE_RECORDER_ROLE"), BRIDGE_RECORDER_ADDRESS)`, lanjutkan dengan `createProgram`, lalu uji 1 setoran.

### Alternatif Deploy Lewat Browser (Tanpa Termux)

Keempat file artefak hasil kompilasi (`ABI` + `bytecode`, Solidity `0.8.24`, `evm_version = "paris"`, optimizer `200` runs) sudah tersedia di dalam `tools-internal/` dan bisa langsung diimpor tanpa menjalankan `forge build`:

- `MustahiqRegistry.json`
- `ZakatLedgerVault.json`
- `ZakatDisbursementLog.json`
- `MultisigZakat.json`

Urutan pemakaian lokal (jangan ditayangkan di GitHub Pages publik):

1. Buka `tools-internal/multisig-zakat.html` (tab **Deploy**), impor `MultisigZakat.json`, lalu deploy dua kontrak `MultisigZakat` terpisah (`ADMIN_MULTISIG` dan `DISTRIBUTOR_MULTISIG`, pemilik tidak tumpang tindih).
2. Buka `tools-internal/deploy-zakat.html`, impor `MustahiqRegistry.json`, `ZakatLedgerVault.json`, dan `ZakatDisbursementLog.json`, isi 5 alamat peran serta parameter batas, lalu jalankan deploy berurutan dengan transaksi legacy (`{ type: 0 }`) pada Sidra Chain (`chainId: 97453`, RPC `https://sidrachain.com`).
3. Setelah ketiga kontrak aktif, unduh `sidra-97453.json`, eksekusi `ZakatLedgerVault.setDisbursementLog(dlog)` dari `ADMIN_MULTISIG`, klik **Cek Tautan Read-Only** sampai seluruh pemeriksaan cocok, baru aktifkan `BRIDGE_RECORDER_ROLE`.

## GitHub Pages

1. Push ke branch `main`.
2. Buka **Settings → Pages**.
3. Pilih **Deploy from a branch**, branch `main`, folder `/docs`, lalu **Save**.

Halaman aplikasi yang dipublikasikan hanya `docs/index.html` (baca-saja). Berkas lain di `docs/` juga ikut dapat diakses publik. `tools-internal/` tidak disajikan Pages, tetapi tetap terbaca bila repositorinya publik.

Jika halaman gagal terhubung, tekan **Pakai node.sidrachain.com**.

## Urutan pasca-deploy

`setDisbursementLog` oleh admin, lalu `bash verify-deploy.sh`, lalu `grantRole` bridge, lalu `createProgram`.

## Keterbatasan

- Tidak ada jurnal koreksi untuk salah nominal, refund, atau reversal bank.
- Pemberian peran operasional berlaku langsung.
- Biaya operasional amil ke vendor tidak bisa dicatat.
- Batas harian memakai hari UTC (reset 07.00 WIB).
- Kontrak tidak upgradeable.

Jangan pernah commit private key, seed phrase, atau `.env`.
