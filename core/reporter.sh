#!/bin/bash

# Pardus FileGuard
# Temel raporlama modülü

: "${PROJECT_ROOT:=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)}"
: "${REPORT_DIR:=$PROJECT_ROOT/reports}"

LAST_REPORT_FILE=""

# Log modülü yüklüyse kayıt yazar.
_report_log() {
    local level="$1"
    local message="$2"

    if declare -F log_message >/dev/null 2>&1; then
        log_message "$level" "$message"
    fi
}

# Dosya listesini izin ve sayısal UID/GID bilgisiyle birlikte rapora yazar.
_write_file_section() {
    local title="$1"
    shift
    local files=("$@")
    local file_path
    local meta

    printf '%s (%d)\n' "$title" "${#files[@]}"
    printf '%s\n' "----------------------------------------"

    if [[ "${#files[@]}" -eq 0 ]]; then
        printf '  Bulunamadı.\n\n'
        return 0
    fi

    for file_path in "${files[@]}"; do
        meta="$(stat -c '%A %U(%u):%G(%g)' -- "$file_path" 2>/dev/null || printf 'bilinmiyor')"
        printf '  - [%s] %s\n' "$meta" "$file_path"
    done
    printf '\n'
}

# Aynı saniye çakışmalarını önleyerek 600 izinli benzersiz rapor dosyası oluşturur.
_allocate_report_file() {
    local output_dir="$1"
    local timestamp="$2"
    local seq=0
    local candidate

    while [[ "$seq" -le 999 ]]; do
        if [[ "$seq" -eq 0 ]]; then
            candidate="$output_dir/scan_report_${timestamp}.txt"
        else
            candidate="$output_dir/scan_report_${timestamp}_${seq}.txt"
        fi

        # set -C (noclobber) ile atomik oluşturma; umask 077 ile 600 izin
        if (umask 077 && set -C && : > "$candidate") 2>/dev/null; then
            printf '%s' "$candidate"
            return 0
        fi
        seq=$((seq + 1))
    done

    return 1
}

# Tarama sonuçlarını zaman damgalı ve benzersiz bir metin dosyasına kaydeder.
generate_scan_report() {
    local target_dir="${1:-}"
    local output_dir="${2:-$REPORT_DIR}"
    local now_epoch
    local timestamp
    local display_time
    local report_path
    local status_label
    local err_msg

    if [[ ! -d "$output_dir" ]]; then
        if ! (umask 077 && mkdir -p -- "$output_dir") 2>/dev/null; then
            printf 'HATA: Rapor dizini oluşturulamadı: %s\n' "$output_dir" >&2
            _report_log "ERROR" "Rapor dizini oluşturulamadı: $output_dir"
            return 1
        fi
    fi

    # Dosya adı ve rapor içeriği için tek bir anlık zaman damgası kullan
    now_epoch="$(date '+%s')"
    timestamp="$(date -d "@$now_epoch" '+%Y%m%d_%H%M%S')"
    display_time="$(date -d "@$now_epoch" '+%Y-%m-%d %H:%M:%S')"

    if ! report_path="$(_allocate_report_file "$output_dir" "$timestamp")"; then
        printf 'HATA: Benzersiz rapor dosyası oluşturulamadı: %s\n' "$output_dir" >&2
        _report_log "ERROR" "Benzersiz rapor dosyası oluşturulamadı: $output_dir"
        return 1
    fi

    case "${SCAN_STATUS:-ok}" in
        ok)
            status_label="Tamamlandı"
            ;;
        partial)
            status_label="Kısmi (erişim engelleri nedeniyle bazı dosya veya dizinler atlandı)"
            ;;
        *)
            status_label="Başarısız"
            ;;
    esac

    {
        printf 'PARDUS FILEGUARD - TARAMA RAPORU\n'
        printf '%s\n\n' "========================================"
        printf 'Tarih: %s\n' "$display_time"
        printf 'Taranan dizin: %s\n' "$target_dir"
        printf 'Tarama durumu: %s\n\n' "$status_label"
        printf 'ÖZET\n'
        printf '%s\n' "----------------------------------------"
        printf 'Herkese yazılabilir dosyalar: %d\n' "${#WORLD_WRITABLE_FILES[@]}"
        printf 'Sahibi olmayan dosyalar: %d\n' "${#UNOWNED_FILES[@]}"
        printf 'Çalıştırılabilir betikler: %d\n' "${#EXECUTABLE_SCRIPTS[@]}"
        printf 'Erişim hataları: %d\n\n' "${#SCAN_ACCESS_ERRORS[@]}"

        _write_file_section "HERKESE YAZILABİLİR DOSYALAR" "${WORLD_WRITABLE_FILES[@]}"
        _write_file_section "SAHİBİ OLMAYAN DOSYALAR" "${UNOWNED_FILES[@]}"
        _write_file_section "ÇALIŞTIRILABİLİR BETİKLER" "${EXECUTABLE_SCRIPTS[@]}"

        if [[ "${#SCAN_ACCESS_ERRORS[@]}" -gt 0 ]]; then
            printf 'ERİŞİM HATALARI (%d)\n' "${#SCAN_ACCESS_ERRORS[@]}"
            printf '%s\n' "----------------------------------------"
            for err_msg in "${SCAN_ACCESS_ERRORS[@]}"; do
                printf '  - %s\n' "$err_msg"
            done
            printf '\n'
        fi
    } > "$report_path" 2>/dev/null || {
        printf 'HATA: Rapor dosyasına yazılamadı: %s\n' "$report_path" >&2
        _report_log "ERROR" "Rapor dosyasına yazılamadı: $report_path"
        rm -f -- "$report_path" 2>/dev/null
        return 1
    }

    LAST_REPORT_FILE="$report_path"
    _report_log "INFO" "Rapor oluşturuldu: $LAST_REPORT_FILE"
    return 0
}
