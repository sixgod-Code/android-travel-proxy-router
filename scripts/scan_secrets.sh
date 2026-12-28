#!/usr/bin/env bash
# scan_secrets.sh — 公开仓库零泄露安全自检脚本
set -euo pipefail

PATTERNS=(
  'ghp_[A-Za-z0-9]{20,}'
  'gho_[A-Za-z0-9]{20,}'
  'cfut_[A-Za-z0-9]{20,}'
  'sk-[A-Za-z0-9_-]{20,}'
  'vless://|anytls://|hysteria2://|ss://|trojan://'
  'dpdns\.org'
  '192\.168\.9\.'
  'Dos_L_|Dos_Z_'
  'Sixgod23|kiSs2233'
  '149\.248\.46\.181|66\.42\.102\.127|34\.4\.210\.206|66\.42\.33\.114'
  'f2:9b:b6:9e:83:01|c6:17:17:e8:dc:73|08:9b:4b:14:c0:b9'
  'kfree5580|sixgodhk|sixgodusa|sixgodtest|congbin@proton'
)

hits=0
for pat in "${PATTERNS[@]}"; do
  if git grep -n -E "$pat" -- ':!scripts/scan_secrets.sh' >/dev/null 2>&1; then
    echo "[LEAK] Pattern matched: $pat"
    git grep -n -E "$pat" -- ':!scripts/scan_secrets.sh'
    hits=$((hits + 1))
  fi
done

if [ "$hits" -eq 0 ]; then
  echo "SECRET_AUDIT=0 (CLEAN)"
else
  echo "SECRET_AUDIT=${hits} (FAILED)" >&2
  exit 1
fi
