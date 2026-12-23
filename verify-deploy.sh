#!/usr/bin/env bash
# Verifikasi on-chain (hanya membaca). Jalankan SEBELUM membuka BRIDGE_RECORDER_ROLE.
set -uo pipefail

die() { printf 'BERHENTI: %s\n' "$*" >&2; exit 2; }
cd "$(dirname "$0")" || die "Direktori repo tidak bisa dibuka."

CHAIN=97453
OUT="deployments/sidra-${CHAIN}.json"

command -v cast >/dev/null 2>&1 || die "cast tidak ada (pasang Foundry: foundryup)."
command -v jq >/dev/null 2>&1 || die "jq tidak ada (pkg install jq / apt install -y jq)."
[ -f .env ] || die ".env tidak ada."
[ -f "$OUT" ] || die "$OUT tidak ada. Jalankan deploy-termux.sh --broadcast atau --ringkasan."

set -a
# shellcheck disable=SC1091
source .env || die ".env gagal dimuat."
set +a
export RPC_URL="${RPC_URL:-https://node.sidrachain.com}"

for name in BRIDGE_RECORDER_ADDRESS INITIAL_MAX_DISBURSEMENT_IDR INITIAL_DAILY_LIMIT_IDR; do
  [ -n "${!name:-}" ] || die "$name kosong di .env."
done

REGISTRY="$(jq -r '.MustahiqRegistry // empty' "$OUT")"
VAULT="$(jq -r '.ZakatLedgerVault // empty' "$OUT")"
DLOG="$(jq -r '.ZakatDisbursementLog // empty' "$OUT")"
for a in "$REGISTRY" "$VAULT" "$DLOG"; do
  [[ "$a" =~ ^0x[0-9a-fA-F]{40}$ ]] || die "Alamat di $OUT tidak valid."
done
[ "$(jq -r '.chainId' "$OUT")" = "$CHAIN" ] || die "chainId di $OUT bukan $CHAIN."
[ "$(cast chain-id --rpc-url "$RPC_URL" 2>/dev/null)" = "$CHAIN" ] || die "RPC tidak menjawab atau bukan chainId $CHAIN."

FAILS=0

# check <label> <harapan> <alamat> <signature> [argumen...]
check() {
  local label="$1" expected="$2" target="$3" sig="$4" actual
  shift 4
  if ! actual="$(cast call "$target" "$sig" "$@" --rpc-url "$RPC_URL" 2>/dev/null)"; then
    actual="(pemanggilan gagal)"
  else
    actual="${actual%% *}"   # buang anotasi seperti "[5e7]"
  fi
  if [ "${actual,,}" = "${expected,,}" ]; then
    printf 'LULUS  %s\n' "$label"
  else
    printf 'GAGAL  %s | harapan: %s | di chain: %s\n' "$label" "$expected" "$actual"
    FAILS=$((FAILS + 1))
  fi
}

ROLE="$(cast keccak "BRIDGE_RECORDER_ROLE")" || die "cast keccak gagal."

check "vault.disbursementLog = ZakatDisbursementLog" "$DLOG" "$VAULT" "disbursementLog()(address)"
check "dlog.vault = ZakatLedgerVault" "$VAULT" "$DLOG" "vault()(address)"
check "vault.accessRegistry = MustahiqRegistry" "$REGISTRY" "$VAULT" "accessRegistry()(address)"
check "dlog.accessRegistry = MustahiqRegistry" "$REGISTRY" "$DLOG" "accessRegistry()(address)"
check "dlog.maxDisbursementIDR sesuai .env" "$INITIAL_MAX_DISBURSEMENT_IDR" "$DLOG" "maxDisbursementIDR()(uint256)"
check "dlog.dailyLimitIDR sesuai .env" "$INITIAL_DAILY_LIMIT_IDR" "$DLOG" "dailyLimitIDR()(uint256)"
check "BRIDGE_RECORDER_ROLE belum aktif" "false" "$REGISTRY" "hasRole(bytes32,address)(bool)" "$ROLE" "$BRIDGE_RECORDER_ADDRESS"

echo
if [ "$FAILS" -gt 0 ]; then
  echo "HASIL: GAGAL ($FAILS pemeriksaan). JANGAN membuka BRIDGE_RECORDER_ROLE."
  exit 1
fi
echo "HASIL: LULUS. Transaksi 2 (grantRole) boleh diajukan."
