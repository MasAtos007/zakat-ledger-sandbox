#!/usr/bin/env bash
# Deploy zakat-ledger dari Termux (lokal di ponsel). Tidak pernah menyentuh VPS.
# Pakai: bash deploy-termux.sh [--dry-run | --broadcast | --ringkasan]
set -euo pipefail
umask 077

CHAIN=97453
OUT="deployments/sidra-${CHAIN}.json"
RUN="broadcast/DeployZakatLedger.s.sol/${CHAIN}/run-latest.json"

die() { printf 'BERHENTI: %s\n' "$*" >&2; exit 1; }
info() { printf '\n== %s\n' "$*"; }

MODE="${1:---dry-run}"
case "$MODE" in
  --dry-run|--broadcast|--ringkasan) ;;
  *) die "Opsi tidak dikenal. Pakai --dry-run (default), --broadcast, atau --ringkasan." ;;
esac
[ "$#" -le 1 ] || die "Hanya satu opsi yang diterima."

# --- Pagar lingkungan: hanya Termux (atau proot-distro di dalamnya) ---
is_termux() {
  [ -n "${TERMUX_VERSION:-}" ] && return 0
  case "${PREFIX:-}" in *com.termux*) return 0 ;; esac
  [ -d /data/data/com.termux ] && return 0
  case "$(uname -r)" in *PRoot-Distro*|*android*) return 0 ;; esac
  return 1
}
is_termux || die "Ini bukan Termux. Skrip ini tidak boleh dijalankan di VPS."

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd -P)"
case "$SCRIPT_DIR/" in
  /opt/sidra/*|/opt/base-arb/*) die "Repo berada di direktori produksi yang dilarang." ;;
esac
cd "$SCRIPT_DIR"

# --- Prasyarat ---
info "Cek prasyarat"
command -v forge >/dev/null 2>&1 && command -v cast >/dev/null 2>&1 || die \
"forge/cast tidak ada. Di Ubuntu proot-distro:
  curl -L https://foundry.paradigm.xyz | bash && source ~/.bashrc && foundryup"
command -v jq >/dev/null 2>&1 || die "jq tidak ada. Termux: pkg install jq  |  Ubuntu proot: apt install -y jq"
[ -f foundry.toml ] || die "foundry.toml tidak ada. Jalankan dari dalam repo zakat-ledger."
[ -f lib/forge-std/src/Script.sol ] && [ -d lib/openzeppelin-contracts/contracts ] || die \
"Dependensi belum terpasang:
  git init
  forge install OpenZeppelin/openzeppelin-contracts@v5.0.2 foundry-rs/forge-std@v1.9.4"
[ -f .env ] || die ".env tidak ada: cp .env.example .env lalu isi."
KEYSTORE="${FOUNDRY_KEYSTORE_DIR:-$HOME/.foundry/keystores}/deployer"
[ -f "$KEYSTORE" ] || die "Keystore 'deployer' tidak ada: cast wallet import deployer --interactive"

# Tolak rahasia di .env tanpa pernah mencetak isinya.
if grep -qiE '^[[:space:]]*(export[[:space:]]+)?[A-Z_]*(PRIVATE_KEY|MNEMONIC|SEED|PASSWORD)[A-Z_]*=' .env; then
  die ".env memuat variabel rahasia. Hapus, pakai keystore."
fi

set -a
# shellcheck disable=SC1091
source .env
set +a
export RPC_URL="${RPC_URL:-https://node.sidrachain.com}"

# --- Validasi variabel ---
info "Validasi .env"
[ "${EXPECTED_CHAIN_ID:-}" = "$CHAIN" ] || die "EXPECTED_CHAIN_ID wajib $CHAIN."

SEEN=" "
for name in ADMIN_MULTISIG VERIFIER_ADDRESS BRIDGE_RECORDER_ADDRESS DISTRIBUTOR_MULTISIG AUDITOR_ADDRESS; do
  value="${!name:-}"
  [[ "$value" =~ ^0x[0-9a-fA-F]{40}$ ]] || die "$name kosong atau bukan alamat."
  [[ ! "$value" =~ ^0x0{40}$ ]] || die "$name tidak boleh alamat nol."
  lower="${value,,}"
  case "$SEEN" in *" $lower "*) die "$name sama dengan peran lain. Satu alamat satu peran." ;; esac
  SEEN="$SEEN$lower "
done

for name in INITIAL_MAX_DISBURSEMENT_IDR INITIAL_DAILY_LIMIT_IDR; do
  [[ "${!name:-}" =~ ^[1-9][0-9]{0,17}$ ]] || die "$name wajib bilangan bulat positif tanpa titik/koma."
done
(( INITIAL_DAILY_LIMIT_IDR >= INITIAL_MAX_DISBURSEMENT_IDR )) \
  || die "INITIAL_DAILY_LIMIT_IDR harus >= INITIAL_MAX_DISBURSEMENT_IDR."

ACTUAL_CHAIN="$(cast chain-id --rpc-url "$RPC_URL" 2>/dev/null)" \
  || die "RPC tidak menjawab. Periksa RPC_URL (endpoint yang tercatat di ledger: node.sidrachain.com)."
[ "$ACTUAL_CHAIN" = "$CHAIN" ] || die "chainId RPC = $ACTUAL_CHAIN, seharusnya $CHAIN."
echo "OK: chainId $CHAIN"

write_summary() {
  [ -f "$RUN" ] || die "$RUN tidak ada."
  [ ! -e "$OUT" ] || die "$OUT sudah ada; tidak ditimpa."
  jq -e '(.receipts | length) >= 3 and (.receipts | all(.status == "0x1"))' "$RUN" >/dev/null \
    || die "Ada transaksi gagal atau belum ada receipt. Periksa explorer; JANGAN deploy ulang dulu."

  local names=(MustahiqRegistry ZakatLedgerVault ZakatDisbursementLog) addrs=() n a code
  for n in "${names[@]}"; do
    a="$(jq -r --arg n "$n" '[.transactions[] | select(.transactionType=="CREATE" and .contractName==$n)
          | .contractAddress] | if length==1 then .[0] else empty end' "$RUN")"
    [[ "$a" =~ ^0x[0-9a-fA-F]{40}$ ]] || die "Alamat $n tidak ditemukan secara unik di $RUN."
    code="$(cast code "$a" --rpc-url "$RPC_URL" 2>/dev/null)" || die "Gagal membaca kode $n."
    [ -n "$code" ] && [ "$code" != "0x" ] || die "Tidak ada kode di alamat $n."
    addrs+=("$(cast to-check-sum-address "$a")")
  done

  mkdir -p deployments
  jq -n --argjson chain "$CHAIN" --arg r "${addrs[0]}" --arg v "${addrs[1]}" --arg d "${addrs[2]}" \
        --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        '{chainId:$chain, deployedAt:$at, MustahiqRegistry:$r, ZakatLedgerVault:$v, ZakatDisbursementLog:$d}' \
        > "$OUT.tmp"
  mv "$OUT.tmp" "$OUT"
  echo "Ringkasan disimpan: $OUT"
  print_calldata "${addrs[@]}"
}

print_calldata() {
  local registry="$1" vault="$2" dlog="$3" role tx1 tx2 current
  role="$(cast keccak "BRIDGE_RECORDER_ROLE")"
  tx1="$(cast calldata "setDisbursementLog(address)" "$dlog")"
  tx2="$(cast calldata "grantRole(bytes32,address)" "$role" "$BRIDGE_RECORDER_ADDRESS")"
  current="$(cast call "$vault" "disbursementLog()(address)" --rpc-url "$RPC_URL" 2>/dev/null || true)"

  info "Transaksi untuk ADMIN_MULTISIG $ADMIN_MULTISIG"
  echo "TRANSAKSI 1 (sekali saja): vault.setDisbursementLog(dlog)"
  if [ "${current,,}" = "${dlog,,}" ]; then
    echo "  SUDAH dijalankan saat deploy (deployer = admin). Jangan kirim lagi."
  else
    printf '  to   : %s\n  value: 0\n  data : %s\n' "$vault" "$tx1"
  fi
  echo
  echo "TRANSAKSI 2: HANYA SETELAH 'bash verify-deploy.sh' LULUS semua"
  printf '  to   : %s\n  value: 0\n  data : %s\n' "$registry" "$tx2"
}

if [ "$MODE" = "--ringkasan" ]; then
  info "Menyusun ringkasan dari broadcast terakhir (tidak mengirim transaksi)"
  write_summary
  exit 0
fi

if [ "$MODE" = "--broadcast" ]; then
  [ ! -e "$OUT" ] || die "$OUT sudah ada (sudah pernah deploy). Pindahkan dulu jika memang ingin deploy baru."
fi

# --- Build dan test wajib lulus ---
command -v termux-wake-lock >/dev/null 2>&1 && termux-wake-lock || true
info "forge build"
forge build || die "Build gagal."
info "forge test"
forge test || die "Ada test gagal. Deploy dibatalkan."

ARGS=(script script/DeployZakatLedger.s.sol --rpc-url "$RPC_URL" --account deployer --legacy)

if [ "$MODE" = "--dry-run" ]; then
  info "DRY-RUN (tidak mengirim transaksi)"
  forge "${ARGS[@]}" || die "Simulasi gagal."
  echo
  echo "Dry-run selesai. Alamat pada simulasi bukan alamat final."
  exit 0
fi

info "BROADCAST ke chainId $CHAIN"
cat <<INFO
  admin        : $ADMIN_MULTISIG
  verifikator  : $VERIFIER_ADDRESS
  bridge       : $BRIDGE_RECORDER_ADDRESS
  pencair      : $DISTRIBUTOR_MULTISIG
  auditor      : $AUDITOR_ADDRESS
  batas/trx    : Rp $INITIAL_MAX_DISBURSEMENT_IDR
  batas/hari   : Rp $INITIAL_DAILY_LIMIT_IDR
  timelock     : ${TIMELOCK_DELAY:-604800} detik
  porsi amil   : ${INITIAL_MAX_AMIL_BPS:-1250} bps
INFO
if [ "${ALLOW_EOA_MULTISIG:-false}" = "true" ]; then
  echo "  PERINGATAN: ALLOW_EOA_MULTISIG=true, pemeriksaan multisig DIMATIKAN."
fi
read -r -p "Ketik DEPLOY-$CHAIN untuk melanjutkan: " answer
[ "$answer" = "DEPLOY-$CHAIN" ] || die "Konfirmasi tidak cocok. Tidak ada yang dikirim."

forge "${ARGS[@]}" --broadcast || die \
"Broadcast gagal atau terputus. JANGAN jalankan --broadcast lagi.
Cek explorer, lalu lanjutkan transaksi yang tertunda:
  set -a; source .env; set +a
  forge script script/DeployZakatLedger.s.sol --rpc-url \"\$RPC_URL\" --account deployer --legacy --broadcast --resume
setelah itu: bash deploy-termux.sh --ringkasan"

write_summary
