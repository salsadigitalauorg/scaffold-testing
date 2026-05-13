#!/usr/bin/env bash
##
# Security scan for secrets using TruffleHog.
#
# Scans the repository while respecting project exclusion patterns, and fails
# when secrets or tracked database dumps are found.
#

set -e
[ "${DREVOPS_DEBUG-}" = "1" ] && set -x

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
PROJECT_DIR="$(dirname "$(dirname "${SCRIPT_DIR}")")"

ARTIFACTS_DIR=${ARTIFACTS_DIR:-"/tmp/artifacts/security-scan"}
EXCLUSIONS_FILE="${PROJECT_DIR}/.github/trufflehog-exclusions.txt"
TMP_EXCLUSIONS_FILE="${ARTIFACTS_DIR}/trufflehog-exclusions.txt"
DB_FILES_LIST="${ARTIFACTS_DIR}/db-files.txt"
EXIT_CODE_FILE="${ARTIFACTS_DIR}/scan_exit_code"

mkdir -p "${ARTIFACTS_DIR}"

echo "==================================================================="
echo "Starting security scan for secrets at $(date '+%Y-%m-%d %H:%M:%S')"
echo "==================================================================="
echo

if [ -f "${EXCLUSIONS_FILE}" ]; then
  echo "[OK] Found exclusions file: ${EXCLUSIONS_FILE}"
  cp "${EXCLUSIONS_FILE}" "${TMP_EXCLUSIONS_FILE}"

  if ! grep -q "scripts\\/sanitize\\.sql" "${TMP_EXCLUSIONS_FILE}"; then
    echo "scripts\\/sanitize\\.sql" >> "${TMP_EXCLUSIONS_FILE}"
  fi
else
  echo "Exclusions file not found, creating a temporary one."
  cat << EOF > "${TMP_EXCLUSIONS_FILE}"
# Sanitize SQL file.
scripts\\/sanitize\\.sql
EOF
fi

FINAL_EXIT_CODE=0

echo "==================================================================="
echo "Scanning repository for secrets..."
echo "==================================================================="
REPO_RESULTS="${ARTIFACTS_DIR}/repo-results.json"

docker run --rm \
  -v "${PROJECT_DIR}:/code" \
  -v "${TMP_EXCLUSIONS_FILE}:/trufflehog-exclusions.txt" \
  trufflesecurity/trufflehog:latest \
  filesystem "/code" \
  --results=verified,unknown \
  --fail \
  -x "/trufflehog-exclusions.txt" \
  --json > "${REPO_RESULTS}" || FINAL_EXIT_CODE=1

if [ -s "${REPO_RESULTS}" ]; then
  echo "[WARN] Potential secrets found in the repository:"
  cat "${REPO_RESULTS}"
  FINAL_EXIT_CODE=1
else
  echo "[OK] No secrets found in the repository."
fi
echo

echo "==================================================================="
echo "Checking for database files in Git..."
echo "==================================================================="
git ls-files "*.sql" "*.sql.*" | grep -v "scripts/sanitize.sql" > "${DB_FILES_LIST}" || true

if [ -s "${DB_FILES_LIST}" ]; then
  echo "[ERROR] Database files found in Git:"
  cat "${DB_FILES_LIST}"
  echo
  echo "Database files should not be committed to Git as they may contain sensitive information."
  FINAL_EXIT_CODE=3
else
  echo "[OK] No database files found in Git."
fi
echo

echo "==================================================================="
echo "Scan completed at $(date '+%Y-%m-%d %H:%M:%S')"
echo "==================================================================="
echo

if [ "${FINAL_EXIT_CODE}" -eq 0 ]; then
  echo "[OK] No secrets or sensitive information found in the codebase."
elif [ "${FINAL_EXIT_CODE}" -eq 3 ]; then
  echo "[ERROR] Database files found in Git."
else
  echo "[WARN] Potential secrets found in the codebase."
  echo "Review the scan results above and in ${ARTIFACTS_DIR}."
fi

echo "${FINAL_EXIT_CODE}" > "${EXIT_CODE_FILE}"

exit "${FINAL_EXIT_CODE}"
