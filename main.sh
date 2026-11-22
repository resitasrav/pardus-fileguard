#!/bin/bash

# Pardus FileGuard
# Dosya İzinleri ve Güvenlik Denetim Aracı

PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
: "${LOG_DIR:=$PROJECT_ROOT/logs}"
: "${REPORT_DIR:=$PROJECT_ROOT/reports}"

# Çekirdek ve arayüz modüllerini yükle
# shellcheck source=core/logger.sh
source "$PROJECT_ROOT/core/logger.sh"
# shellcheck source=core/permissions.sh
source "$PROJECT_ROOT/core/permissions.sh"
# shellcheck source=core/reporter.sh
source "$PROJECT_ROOT/core/reporter.sh"
# shellcheck source=interfaces/cli.sh
source "$PROJECT_ROOT/interfaces/cli.sh"

# Beklenmeyen kesintilerde geçici dosyaları temizle
trap cleanup_permission_temp_files EXIT INT TERM

show_help() {
    printf '======================================\n'
    printf '           PARDUS FILEGUARD           \n'
    printf '======================================\n'
    printf 'Kullanım:\n'
    printf '  ./main.sh --help          Yardım menüsü\n'
    printf '  ./main.sh --scan <dizin>  Hedef dizinde izin taraması yap\n'
    printf '  ./main.sh --cli           Komut satırı modu\n'
    printf '  ./main.sh --tui           Terminal arayüzü\n'
    printf '  ./main.sh --gui           Grafik arayüz\n'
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
    --scan)
        shift
        cli_scan "$@"
        ;;
    --cli)
        shift
        cli_run "$@"
        ;;
    --tui)
        shift
        _reject_extra_args "--tui" "$@" || exit 1
        printf 'TUI modu seçildi.\n'
        ;;
    --gui)
        shift
        _reject_extra_args "--gui" "$@" || exit 1
        printf 'GUI modu seçildi.\n'
        ;;
    *)
        printf 'HATA: Geçersiz veya eksik parametre!\n' >&2
        show_help >&2
        exit 1
        ;;
esac
