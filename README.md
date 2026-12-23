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
| `test/` | Test unit dan invariant untuk tiga kontrak; `MultisigZakat` belum punya test |
| `deployments/` | Alamat kontrak sandbox |
| `docs/` | Halaman publik (`index.html`) dan dokumentasi |
| `tools-internal/` | Panel admin, multisig, dan deploy. Jalankan lokal |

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
