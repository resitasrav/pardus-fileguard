#!/bin/bash

# Pardus FileGuard
# Dosya İzinleri ve Güvenlik Denetim Aracı

FILEGUARD_VERSION="1.0.0"
PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="${CONFIG_FILE:-$PROJECT_ROOT/config/settings.conf}"

# Ortam değişkenleriyle verilen öncelikli yolları sakla
_ENV_LOG_DIR="${LOG_DIR:-}"
_ENV_REPORT_DIR="${REPORT_DIR:-}"
_ENV_BASELINE_DIR="${BASELINE_DIR:-}"
_ENV_SCRIPT_EXTENSIONS="${SCRIPT_EXTENSIONS:-}"

# Yapılandırma dosyasını komut çalıştırmadan güvenli şekilde okur (KEY="VALUE").
load_config() {
    local cfg_path="$1"
    local line
    local key
    local val

    [[ -f "$cfg_path" && -r "$cfg_path" ]] || return 0

    while IFS= read -r line || [[ -n "$line" ]]; do
        # Baş/son boşlukları temizle, yorum ve boş satırları atla
        line="${line#"${line%%[![:space:]]*}"}"
        line="${line%"${line##*[![:space:]]}"}"
        [[ -z "$line" || "$line" == \#* ]] && continue

        if [[ "$line" =~ ^([A-Z_][A-Z0-9_]*)=(.*)$ ]]; then
            key="${BASH_REMATCH[1]}"
            val="${BASH_REMATCH[2]}"
            # Çift veya tek tırnakları kaldır
            if [[ "$val" =~ ^\"(.*)\"$ || "$val" =~ ^\'(.*)\'$ ]]; then
                val="${BASH_REMATCH[1]}"
            fi

            case "$key" in
                DEFAULT_LOG_DIR)
                    [[ -n "$val" ]] && DEFAULT_LOG_DIR="$val"
                    ;;
                DEFAULT_REPORT_DIR)
                    [[ -n "$val" ]] && DEFAULT_REPORT_DIR="$val"
                    ;;
                DEFAULT_BASELINE_DIR)
                    [[ -n "$val" ]] && DEFAULT_BASELINE_DIR="$val"
                    ;;
                SCRIPT_EXTENSIONS)
                    [[ -n "$val" ]] && SCRIPT_EXTENSIONS="$val"
                    ;;
                BASELINE_PREFIX)
                    [[ -n "$val" ]] && BASELINE_PREFIX="$val"
                    ;;
                DEFAULT_TEMPLATE)
                    [[ -n "$val" ]] && DEFAULT_TEMPLATE="$val"
                    ;;
                DEFAULT_CRON_SCHEDULE)
                    [[ -n "$val" ]] && DEFAULT_CRON_SCHEDULE="$val"
                    ;;
            esac
        fi
    done < "$cfg_path"
}

load_config "$CONFIG_FILE"

# Öncelik sırası: Ortam değişkeni > config/settings.conf > varsayılan proje yolu
LOG_DIR="${_ENV_LOG_DIR:-${DEFAULT_LOG_DIR:-$PROJECT_ROOT/logs}}"
REPORT_DIR="${_ENV_REPORT_DIR:-${DEFAULT_REPORT_DIR:-$PROJECT_ROOT/reports}}"
BASELINE_DIR="${_ENV_BASELINE_DIR:-${DEFAULT_BASELINE_DIR:-$PROJECT_ROOT/reports/baselines}}"
if [[ -n "$_ENV_SCRIPT_EXTENSIONS" ]]; then
    SCRIPT_EXTENSIONS="$_ENV_SCRIPT_EXTENSIONS"
fi

# Çekirdek ve arayüz modüllerini yükle
# shellcheck source=core/logger.sh
source "$PROJECT_ROOT/core/logger.sh"
# shellcheck source=core/permissions.sh
source "$PROJECT_ROOT/core/permissions.sh"
# shellcheck source=core/integrity.sh
source "$PROJECT_ROOT/core/integrity.sh"
# shellcheck source=core/reporter.sh
source "$PROJECT_ROOT/core/reporter.sh"
# shellcheck source=core/cron.sh
source "$PROJECT_ROOT/core/cron.sh"
# shellcheck source=interfaces/cli.sh
source "$PROJECT_ROOT/interfaces/cli.sh"
# shellcheck source=interfaces/tui.sh
source "$PROJECT_ROOT/interfaces/tui.sh"
# shellcheck source=interfaces/gui.sh
source "$PROJECT_ROOT/interfaces/gui.sh"

# Beklenmeyen kesintilerde geçici dosyaları temizle
trap cleanup_permission_temp_files EXIT INT TERM

show_help() {
    printf '==============================================================\n'
    printf '                   PARDUS FILEGUARD (%s)                   \n' "$FILEGUARD_VERSION"
    printf '==============================================================\n'
    printf 'Kullanım:\n'
    printf '  ./main.sh --help                                    Yardım menüsü\n'
    printf '  ./main.sh --version                                 Sürüm bilgisini göster\n'
    printf '  ./main.sh --check                                   Sistem bağımlılıklarını kontrol et\n'
    printf '  ./main.sh --scan <dizin>                            Hedef dizinde izin taraması yap\n'
    printf '  ./main.sh --fix <dizin> [--dry-run|--apply]         Herkese yazılabilir dosyaları düzelt\n'
    printf '  ./main.sh --template <dizin> <şablon> [--apply]     Güvenli izin şablonu uygula (strict|standard|shared)\n'
    printf '  ./main.sh --chown <dizin> <sahip[:grup]> [--apply]  Kontrollü sahiplik değişikliği yap\n'
    printf '  ./main.sh --baseline <dizin> [dosya]                SHA-256 temel çizgisi oluştur\n'
    printf '  ./main.sh --verify <dizin> <baseline>               SHA-256 bütünlük doğrulaması yap\n'
    printf '  ./main.sh --cron <list|add|remove> [argümanlar]     Zamanlanmış taramaları (cron) yönet\n'
    printf '  ./main.sh --cli                                     Komut satırı modu\n'
    printf '  ./main.sh --tui                                     Terminal arayüzü\n'
    printf '  ./main.sh --gui                                     Grafik arayüz\n'
}

_reject_extra_args() {
    local option_name="$1"
    shift

    if [[ "$#" -gt 0 ]]; then
        printf 'HATA: %s parametresi ek argüman kabul etmez: %s\n' "$option_name" "$1" >&2
        show_help >&2
        return 1
    fi

    return 0
}

case "${1:-}" in
    --help|-h)
        opt="$1"
        shift
        _reject_extra_args "$opt" "$@" || exit 1
        show_help
        ;;
    --version|-v)
        opt="$1"
        shift
        _reject_extra_args "$opt" "$@" || exit 1
        printf 'Pardus FileGuard %s\n' "$FILEGUARD_VERSION"
        ;;
    --check)
        shift
        _reject_extra_args "--check" "$@" || exit 1
        cli_check_env
        ;;
    --scan)
        shift
        cli_scan "$@"
        ;;
    --fix)
        shift
        cli_fix "$@"
        ;;
    --template)
        shift
        cli_template "$@"
        ;;
    --chown)
        shift
        cli_chown "$@"
        ;;
    --baseline)
        shift
        cli_baseline "$@"
        ;;
    --verify)
        shift
        cli_verify "$@"
        ;;
    --cron)
        shift
        cli_cron "$@"
        ;;
    --cli)
        shift
        cli_run "$@"
        ;;
    --tui)
        shift
        _reject_extra_args "--tui" "$@" || exit 1
        tui_run
        ;;
    --gui)
        shift
        _reject_extra_args "--gui" "$@" || exit 1
        gui_run
        ;;
    *)
        printf 'HATA: Geçersiz veya eksik parametre!\n' >&2
        show_help >&2
        exit 1
        ;;
esac
