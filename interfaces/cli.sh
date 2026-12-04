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

# Bütünlük doğrulama özetini terminale yazdırır.
print_integrity_summary() {
    local target_dir="$1"
    local baseline_file="$2"
    local verify_rc="${3:-0}"

    printf 'PARDUS FILEGUARD - BÜTÜNLÜK DENETİMİ\n'
    printf '====================================\n\n'
    printf 'Taranan dizin: %s\n' "$target_dir"
    printf 'Temel çizgi: %s\n\n' "$baseline_file"

    printf 'Doğrulanan (sağlam) dosyalar: %d\n' "${INTEGRITY_VERIFIED_COUNT:-0}"
    _print_file_group "Değiştirilen dosyalar" "${INTEGRITY_MODIFIED_FILES[@]}"
    _print_file_group "Silinen dosyalar" "${INTEGRITY_DELETED_FILES[@]}"
    _print_file_group "Yeni eklenen dosyalar" "${INTEGRITY_ADDED_FILES[@]}"

    if [[ "${#INTEGRITY_ACCESS_ERRORS[@]}" -gt 0 ]]; then
        printf '\nErişim hatası sayısı: %d\n' "${#INTEGRITY_ACCESS_ERRORS[@]}"
    fi

    if [[ -n "${LAST_REPORT_FILE:-}" ]]; then
        printf '\nRapor kaydedildi: %s\n' "$LAST_REPORT_FILE"
    fi

    case "$verify_rc" in
        "$INTEGRITY_EXIT_CHANGED")
            printf '\nUYARI: Dosya bütünlüğünde değişiklik tespit edildi!\n'
            ;;
        "$INTEGRITY_EXIT_PARTIAL")
            printf '\nUYARI: Bütünlük denetimi kısmi olarak tamamlandı (bazı dosyalara erişilemedi).\n'
            ;;
        *)
            printf '\nBütünlük denetimi tamamlandı: Tüm dosyalar sağlam.\n'
            ;;
    esac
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

# --baseline komutu için SHA-256 temel çizgisi oluşturur.
cli_baseline() {
    local target_dir="${1:-}"
    local custom_output="${2:-}"
    local base_rc=0

    if [[ "$#" -eq 0 || -z "$target_dir" ]]; then
        printf 'HATA: --baseline parametresi için hedef dizin belirtilmelidir.\n' >&2
        printf 'Kullanım: ./main.sh --baseline <hedef_dizin> [çıktı_dosyası]\n' >&2
        if declare -F log_error >/dev/null 2>&1; then
            log_error "--baseline parametresi için hedef dizin verilmedi."
        fi
        return 1
    fi

    if [[ "$#" -gt 2 ]]; then
        printf 'HATA: --baseline için beklenmeyen ek parametre: %s\n' "$3" >&2
        printf 'Kullanım: ./main.sh --baseline <hedef_dizin> [çıktı_dosyası]\n' >&2
        return 1
    fi

    create_integrity_baseline "$target_dir" "$custom_output" || base_rc=$?
    if [[ "$base_rc" -eq "$INTEGRITY_EXIT_ERROR" ]]; then
        return "$INTEGRITY_EXIT_ERROR"
    fi

    printf 'PARDUS FILEGUARD - TEMEL ÇİZGİ (BASELINE)\n'
    printf '=========================================\n\n'
    printf 'Taranan dizin: %s\n' "$target_dir"
    printf 'Kaydedilen dosya sayısı: %d\n' "$INTEGRITY_BASELINED_COUNT"
    printf 'Temel çizgi dosyası: %s\n' "$LAST_BASELINE_FILE"

    if [[ "$base_rc" -eq "$INTEGRITY_EXIT_PARTIAL" ]]; then
        printf '\nUYARI: Temel çizgi kısmi oluşturuldu (bazı dosya veya dizinlere erişilemedi).\n'
    else
        printf '\nTemel çizgi başarıyla oluşturuldu.\n'
    fi

    return "$base_rc"
}

# --verify komutu için SHA-256 bütünlük doğrulaması çalıştırır.
cli_verify() {
    local target_dir="${1:-}"
    local baseline_file="${2:-}"
    local verify_rc=0

    if [[ "$#" -lt 2 || -z "$target_dir" || -z "$baseline_file" ]]; then
        printf 'HATA: --verify parametresi için hedef dizin ve temel çizgi dosyası belirtilmelidir.\n' >&2
        printf 'Kullanım: ./main.sh --verify <hedef_dizin> <temel_çizgi_dosyası>\n' >&2
        if declare -F log_error >/dev/null 2>&1; then
            log_error "--verify için eksik parametre verildi."
        fi
        return 1
    fi

    if [[ "$#" -gt 2 ]]; then
        printf 'HATA: --verify için beklenmeyen ek parametre: %s\n' "$3" >&2
        printf 'Kullanım: ./main.sh --verify <hedef_dizin> <temel_çizgi_dosyası>\n' >&2
        return 1
    fi

    verify_integrity "$target_dir" "$baseline_file" || verify_rc=$?
    if [[ "$verify_rc" -eq "$INTEGRITY_EXIT_ERROR" ]]; then
        return "$INTEGRITY_EXIT_ERROR"
    fi

    generate_integrity_report "$target_dir" "$baseline_file" || return "$INTEGRITY_EXIT_ERROR"
    print_integrity_summary "$target_dir" "$baseline_file" "$verify_rc"
    return "$verify_rc"
}

# --cli alt komutlarını yönlendirir.
cli_run() {
    case "${1:-}" in
        "")
            printf 'CLI modu seçildi.\n'
            printf 'Kullanım:\n'
            printf '  ./main.sh --scan <hedef_dizin>\n'
            printf '  ./main.sh --baseline <hedef_dizin> [çıktı_dosyası]\n'
            printf '  ./main.sh --verify <hedef_dizin> <temel_çizgi_dosyası>\n'
            ;;
        --scan)
            shift
            cli_scan "$@"
            ;;
        --baseline)
            shift
            cli_baseline "$@"
            ;;
        --verify)
            shift
            cli_verify "$@"
            ;;
        *)
            printf 'HATA: Geçersiz CLI parametresi: %s\n' "$1" >&2
            printf 'Kullanım: ./main.sh --help\n' >&2
            return 1
            ;;
    esac
}
