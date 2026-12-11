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
    _print_file_group "SUID/SGID bitli dosyalar" "${SUID_SGID_FILES[@]}"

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

# İzin düzeltme / şablon uygulama özetini terminale yazdırır.
print_permission_action_summary() {
    local target_dir="$1"
    local action_title="$2"
    local mode="$3"
    local action_rc="${4:-0}"
    local mode_label
    local group_label

    if [[ "$mode" == "apply" ]]; then
        mode_label="Uygulama (apply)"
        group_label="Değiştirilen öğeler"
    else
        mode_label="Önizleme (dry-run — değişiklik yapılmadı)"
        group_label="Değiştirilecek öğeler"
    fi

    printf 'PARDUS FILEGUARD - İZİN YÖNETİMİ\n'
    printf '=================================\n\n'
    printf 'Hedef dizin: %s\n' "$target_dir"
    printf 'İşlem: %s\n' "$action_title"
    printf 'Kip: %s\n\n' "$mode_label"

    _print_file_group "$group_label" "${PERM_CHANGED_ITEMS[@]}"
    printf 'Değişiklik gerekmeyen / atlanan öğeler: %d\n' "${PERM_SKIPPED_COUNT:-0}"

    if [[ "${#PERM_FAILED_ITEMS[@]}" -gt 0 ]]; then
        printf '\nBaşarısız işlem sayısı: %d\n' "${#PERM_FAILED_ITEMS[@]}"
    fi

    if [[ "${#SCAN_ACCESS_ERRORS[@]}" -gt 0 ]]; then
        printf 'Erişim hatası sayısı: %d\n' "${#SCAN_ACCESS_ERRORS[@]}"
    fi

    if [[ -n "${LAST_REPORT_FILE:-}" ]]; then
        printf '\nRapor kaydedildi: %s\n' "$LAST_REPORT_FILE"
    fi

    if [[ "$action_rc" -eq "$SCAN_EXIT_PARTIAL" ]]; then
        printf '\nUYARI: İşlem kısmi olarak tamamlandı (bazı öğelere erişilemedi veya değiştirilemedi).\n'
    elif [[ "$mode" == "dry-run" ]]; then
        printf '\nÖnizleme tamamlandı. Değişiklikleri uygulamak için --apply ekleyin.\n'
    else
        printf '\nİzin güncelleme işlemi tamamlandı.\n'
    fi
}

# --fix komutu için herkese yazılabilir dosyaları önizler veya düzeltir.
cli_fix() {
    local target_dir="${1:-}"
    local mode_flag="${2:-}"
    local mode="dry-run"
    local action_rc=0

    if [[ "$#" -eq 0 || -z "$target_dir" ]]; then
        printf 'HATA: --fix parametresi için hedef dizin belirtilmelidir.\n' >&2
        printf 'Kullanım: ./main.sh --fix <hedef_dizin> [--dry-run|--apply]\n' >&2
        if declare -F log_error >/dev/null 2>&1; then
            log_error "--fix parametresi için hedef dizin verilmedi."
        fi
        return 1
    fi

    if [[ "$#" -gt 2 ]]; then
        printf 'HATA: --fix için beklenmeyen ek parametre: %s\n' "$3" >&2
        printf 'Kullanım: ./main.sh --fix <hedef_dizin> [--dry-run|--apply]\n' >&2
        return 1
    fi

    case "$mode_flag" in
        ""|--dry-run)
            mode="dry-run"
            ;;
        --apply)
            mode="apply"
            ;;
        *)
            printf 'HATA: Geçersiz kip parametresi: %s (--dry-run veya --apply kullanın)\n' "$mode_flag" >&2
            return 1
            ;;
    esac

    fix_world_writable "$target_dir" "$mode" || action_rc=$?
    if [[ "$action_rc" -eq "$SCAN_EXIT_ERROR" ]]; then
        return "$SCAN_EXIT_ERROR"
    fi

    generate_permission_action_report "$target_dir" "Herkese yazılabilir dosyaları düzeltme (o-w)" "$mode" || return "$SCAN_EXIT_ERROR"
    print_permission_action_summary "$target_dir" "Herkese yazılabilir dosyaları düzeltme (o-w)" "$mode" "$action_rc"
    return "$action_rc"
}

# --template komutu için güvenli izin şablonu uygular veya önizler.
cli_template() {
    local target_dir="${1:-}"
    local template_name="${2:-}"
    local mode_flag="${3:-}"
    local mode="dry-run"
    local action_rc=0

    if [[ "$#" -lt 2 || -z "$target_dir" || -z "$template_name" ]]; then
        printf 'HATA: --template parametresi için hedef dizin ve şablon adı belirtilmelidir.\n' >&2
        printf 'Kullanım: ./main.sh --template <hedef_dizin> <strict|standard|shared> [--dry-run|--apply]\n' >&2
        if declare -F log_error >/dev/null 2>&1; then
            log_error "--template için eksik parametre verildi."
        fi
        return 1
    fi

    if [[ "$#" -gt 3 ]]; then
        printf 'HATA: --template için beklenmeyen ek parametre: %s\n' "$4" >&2
        printf 'Kullanım: ./main.sh --template <hedef_dizin> <strict|standard|shared> [--dry-run|--apply]\n' >&2
        return 1
    fi

    case "$mode_flag" in
        ""|--dry-run)
            mode="dry-run"
            ;;
        --apply)
            mode="apply"
            ;;
        *)
            printf 'HATA: Geçersiz kip parametresi: %s (--dry-run veya --apply kullanın)\n' "$mode_flag" >&2
            return 1
            ;;
    esac

    apply_permission_template "$target_dir" "$template_name" "$mode" || action_rc=$?
    if [[ "$action_rc" -eq "$SCAN_EXIT_ERROR" ]]; then
        return "$SCAN_EXIT_ERROR"
    fi

    generate_permission_action_report "$target_dir" "Güvenli izin şablonu: $template_name" "$mode" || return "$SCAN_EXIT_ERROR"
    print_permission_action_summary "$target_dir" "Güvenli izin şablonu: $template_name" "$mode" "$action_rc"
    return "$action_rc"
}

# --chown komutu için kontrollü sahiplik önizleme veya değiştirme yapar.
cli_chown() {
    local target_dir="${1:-}"
    local owner_spec="${2:-}"
    local mode_flag="${3:-}"
    local mode="dry-run"
    local action_rc=0

    if [[ "$#" -lt 2 || -z "$target_dir" || -z "$owner_spec" ]]; then
        printf 'HATA: --chown parametresi için hedef dizin ve sahiplik bilgisi belirtilmelidir.\n' >&2
        printf 'Kullanım: ./main.sh --chown <hedef_dizin> <kullanıcı[:grup]|:grup> [--dry-run|--apply]\n' >&2
        if declare -F log_error >/dev/null 2>&1; then
            log_error "--chown için eksik parametre verildi."
        fi
        return 1
    fi

    if [[ "$#" -gt 3 ]]; then
        printf 'HATA: --chown için beklenmeyen ek parametre: %s\n' "$4" >&2
        printf 'Kullanım: ./main.sh --chown <hedef_dizin> <kullanıcı[:grup]|:grup> [--dry-run|--apply]\n' >&2
        return 1
    fi

    case "$mode_flag" in
        ""|--dry-run)
            mode="dry-run"
            ;;
        --apply)
            mode="apply"
            ;;
        *)
            printf 'HATA: Geçersiz kip parametresi: %s (--dry-run veya --apply kullanın)\n' "$mode_flag" >&2
            return 1
            ;;
    esac

    change_ownership "$target_dir" "$owner_spec" "$mode" || action_rc=$?
    if [[ "$action_rc" -eq "$SCAN_EXIT_ERROR" ]]; then
        return "$SCAN_EXIT_ERROR"
    fi

    generate_permission_action_report "$target_dir" "Sahiplik değişikliği: $owner_spec" "$mode" || return "$SCAN_EXIT_ERROR"
    print_permission_action_summary "$target_dir" "Sahiplik değişikliği: $owner_spec" "$mode" "$action_rc"
    return "$action_rc"
}

# --check komutu ile sistem araçlarını ve ortam uyumluluğunu doğrular.
cli_check_env() {
    local core_tools=("bash" "find" "stat" "grep" "sha256sum" "mktemp" "chown" "chmod")
    local opt_tools=("whiptail" "zenity" "crontab" "shellcheck")
    local tool
    local tool_path
    local missing_core=0
    local os_name="Bilinmiyor"

    if [[ -r /etc/os-release ]]; then
        os_name="$(grep -E '^PRETTY_NAME=' /etc/os-release | head -n 1 | cut -d= -f2- | tr -d '"')"
    fi

    printf 'PARDUS FILEGUARD %s - ORTAM KONTROLÜ\n' "${FILEGUARD_VERSION:-1.0.0}"
    printf '========================================\n\n'
    printf 'İşletim sistemi : %s\n' "$os_name"
    printf 'Bash sürümü     : %s\n' "${BASH_VERSION:-bilinmiyor}"
    printf 'Yapılandırma    : %s\n' "${CONFIG_FILE:-yok}"
    printf 'Log dizini      : %s\n' "${LOG_DIR:-yok}"
    printf 'Rapor dizini    : %s\n\n' "${REPORT_DIR:-yok}"

    printf 'Zorunlu çekirdek araçları:\n'
    for tool in "${core_tools[@]}"; do
        if tool_path="$(command -v "$tool" 2>/dev/null)"; then
            printf '  [OK]    %-12s (%s)\n' "$tool" "$tool_path"
        else
            printf '  [EKSİK] %-12s\n' "$tool"
            missing_core=$((missing_core + 1))
        fi
    done

    printf '\nİsteğe bağlı arayüz ve analiz araçları:\n'
    for tool in "${opt_tools[@]}"; do
        if tool_path="$(command -v "$tool" 2>/dev/null)"; then
            printf '  [OK]    %-12s (%s)\n' "$tool" "$tool_path"
        else
            printf '  [YOK]   %-12s (apt install ile kurulabilir)\n' "$tool"
        fi
    done

    if [[ "$missing_core" -gt 0 ]]; then
        printf '\nHATA: %d zorunlu araç eksik.\n' "$missing_core" >&2
        return 1
    fi

    printf '\nOrtam kontrolü tamamlandı: Tüm zorunlu araçlar hazır.\n'
    return 0
}

# --cron alt komutlarını yönetir (list, add, remove).
cli_cron() {
    local subcmd="${1:-}"
    local job

    case "$subcmd" in
        list)
            if [[ "$#" -gt 1 ]]; then
                printf 'HATA: --cron list ek argüman kabul etmez: %s\n' "$2" >&2
                return 1
            fi
            cron_list_jobs || return 1
            printf 'PARDUS FILEGUARD - ZAMANLANMIŞ TARAMALAR (CRON)\n'
            printf '===============================================\n\n'
            if [[ "${#CRON_JOBS[@]}" -eq 0 ]]; then
                printf 'Kayıtlı Pardus FileGuard cron görevi bulunamadı.\n'
            else
                printf 'Kayıtlı görev sayısı: %d\n' "${#CRON_JOBS[@]}"
                for job in "${CRON_JOBS[@]}"; do
                    printf '  - %s\n' "$job"
                done
            fi
            ;;
        add)
            shift
            if [[ "$#" -lt 1 || -z "${1:-}" ]]; then
                printf 'HATA: --cron add için hedef dizin belirtilmelidir.\n' >&2
                printf 'Kullanım: ./main.sh --cron add <hedef_dizin> [hourly|daily|weekly|"0 3 * * *"]\n' >&2
                return 1
            fi
            if [[ "$#" -gt 2 ]]; then
                printf 'HATA: --cron add için beklenmeyen ek parametre: %s\n' "$3" >&2
                return 1
            fi
            cron_add_job "$1" "${2:-$DEFAULT_CRON_SCHEDULE}" || return 1
            printf 'Cron görevi hazırlandı: %s (%s)\n' "$1" "${2:-$DEFAULT_CRON_SCHEDULE}"
            ;;
        remove)
            if [[ "$#" -gt 1 ]]; then
                printf 'HATA: --cron remove ek argüman kabul etmez: %s\n' "$2" >&2
                return 1
            fi
            cron_list_jobs || return 1
            if [[ "${#CRON_JOBS[@]}" -eq 0 ]]; then
                printf 'Kaldırılacak Pardus FileGuard cron görevi bulunamadı.\n'
                return 0
            fi
            cron_remove_jobs || return 1
            printf 'Tüm Pardus FileGuard cron görevleri kaldırıldı (%d adet).\n' "${#CRON_JOBS[@]}"
            ;;
        *)
            printf 'HATA: Geçersiz veya eksik --cron alt komutu: %s\n' "${subcmd:-<boş>}" >&2
            printf 'Kullanım:\n' >&2
            printf '  ./main.sh --cron list\n' >&2
            printf '  ./main.sh --cron add <hedef_dizin> [hourly|daily|weekly|"0 3 * * *"]\n' >&2
            printf '  ./main.sh --cron remove\n' >&2
            return 1
            ;;
    esac
}

# --cli alt komutlarını yönlendirir.
cli_run() {
    case "${1:-}" in
        "")
            printf 'CLI modu seçildi.\n'
            printf 'Kullanım:\n'
            printf '  ./main.sh --scan <hedef_dizin>\n'
            printf '  ./main.sh --fix <hedef_dizin> [--dry-run|--apply]\n'
            printf '  ./main.sh --template <hedef_dizin> <strict|standard|shared> [--dry-run|--apply]\n'
            printf '  ./main.sh --chown <hedef_dizin> <kullanıcı[:grup]|:grup> [--dry-run|--apply]\n'
            printf '  ./main.sh --baseline <hedef_dizin> [çıktı_dosyası]\n'
            printf '  ./main.sh --verify <hedef_dizin> <temel_çizgi_dosyası>\n'
            printf '  ./main.sh --cron <list|add|remove> ...\n'
            printf '  ./main.sh --check\n'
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
        --check)
            shift
            cli_check_env "$@"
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
        *)
            printf 'HATA: Geçersiz CLI parametresi: %s\n' "$1" >&2
            printf 'Kullanım: ./main.sh --help\n' >&2
            return 1
            ;;
    esac
}
