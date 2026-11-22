#!/bin/bash

# Pardus FileGuard
# Komut satırı arayüzü (CLI) modülü

# Bir kategoriye ait dosya sayısını ve yollarını yazdırır.
_print_file_group() {
    local label="$1"
    shift
    local files=("$@")
    local file_path

    printf '%s: %d\n' "$label" "${#files[@]}"
    for file_path in "${files[@]}"; do
        printf '  - %s\n' "$file_path"
    done
}

# Tarama özetini ve tespit edilen dosyaları terminale yazdırır.
print_scan_summary() {
    local target_dir="$1"
    local scan_rc="${2:-0}"

    printf 'PARDUS FILEGUARD\n'
    printf '==============================\n\n'
    printf 'Taranan dizin: %s\n\n' "$target_dir"

    _print_file_group "Herkese yazılabilir dosyalar" "${WORLD_WRITABLE_FILES[@]}"
    _print_file_group "Sahibi olmayan dosyalar" "${UNOWNED_FILES[@]}"
    _print_file_group "Çalıştırılabilir betikler" "${EXECUTABLE_SCRIPTS[@]}"

    if [[ "${#SCAN_ACCESS_ERRORS[@]}" -gt 0 ]]; then
        printf '\nErişim hatası sayısı: %d\n' "${#SCAN_ACCESS_ERRORS[@]}"
    fi

    if [[ -n "${LAST_REPORT_FILE:-}" ]]; then
        printf '\nRapor kaydedildi: %s\n' "$LAST_REPORT_FILE"
    fi

    if [[ "$scan_rc" -eq "$SCAN_EXIT_PARTIAL" ]]; then
        printf '\nUYARI: Tarama kısmi olarak tamamlandı (bazı dosya veya dizinlere erişilemedi).\n'
    else
        printf '\nTarama tamamlandı.\n'
    fi
}

# --scan komutu için tarama, raporlama ve terminal çıktısını yönetir.
# Dönüş kodları: 0 = tam tarama, 2 = kısmi tarama, 1 = hata.
cli_scan() {
    local target_dir="${1:-}"
    local scan_rc=0

    if [[ "$#" -eq 0 || -z "$target_dir" ]]; then
        printf 'HATA: --scan parametresi için hedef dizin belirtilmelidir.\n' >&2
        printf 'Kullanım: ./main.sh --scan <hedef_dizin>\n' >&2
        if declare -F log_error >/dev/null 2>&1; then
            log_error "--scan parametresi için hedef dizin verilmedi."
        fi
        return 1
    fi

    if [[ "$#" -gt 1 ]]; then
        printf 'HATA: --scan parametresi yalnızca tek bir hedef dizin kabul eder (fazladan parametre: %s).\n' "$2" >&2
        printf 'Kullanım: ./main.sh --scan <hedef_dizin>\n' >&2
        if declare -F log_error >/dev/null 2>&1; then
            log_error "--scan için beklenmeyen ek parametre: $2"
        fi
        return 1
    fi

    run_permission_scan "$target_dir" || scan_rc=$?
    if [[ "$scan_rc" -eq "$SCAN_EXIT_ERROR" ]]; then
        return "$SCAN_EXIT_ERROR"
    fi

    generate_scan_report "$target_dir" || return "$SCAN_EXIT_ERROR"
    print_scan_summary "$target_dir" "$scan_rc"
    return "$scan_rc"
}

# --cli alt komutlarını yönlendirir.
cli_run() {
    case "${1:-}" in
        "")
            printf 'CLI modu seçildi.\n'
            printf 'Kullanım: ./main.sh --scan <hedef_dizin>\n'
            ;;
        --scan)
            shift
            cli_scan "$@"
            ;;
        *)
            printf 'HATA: Geçersiz CLI parametresi: %s\n' "$1" >&2
            printf 'Kullanım: ./main.sh --scan <hedef_dizin>\n' >&2
            return 1
            ;;
    esac
}
