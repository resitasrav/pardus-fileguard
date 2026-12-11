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
    local prefix="${3:-scan_report}"
    local seq=0
    local candidate

    while [[ "$seq" -le 999 ]]; do
        if [[ "$seq" -eq 0 ]]; then
            candidate="$output_dir/${prefix}_${timestamp}.txt"
        else
            candidate="$output_dir/${prefix}_${timestamp}_${seq}.txt"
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

# Yalın dosya yolu listesini rapor bölümü olarak yazar.
_write_plain_section() {
    local title="$1"
    shift
    local items=("$@")
    local item

    printf '%s (%d)\n' "$title" "${#items[@]}"
    printf '%s\n' "----------------------------------------"

    if [[ "${#items[@]}" -eq 0 ]]; then
        printf '  Bulunamadı.\n\n'
        return 0
    fi

    for item in "${items[@]}"; do
        printf '  - %s\n' "$item"
    done
    printf '\n'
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
        printf 'SUID/SGID bitli dosyalar: %d\n' "${#SUID_SGID_FILES[@]}"
        printf 'Erişim hataları: %d\n\n' "${#SCAN_ACCESS_ERRORS[@]}"

        _write_file_section "HERKESE YAZILABİLİR DOSYALAR" "${WORLD_WRITABLE_FILES[@]}"
        _write_file_section "SAHİBİ OLMAYAN DOSYALAR" "${UNOWNED_FILES[@]}"
        _write_file_section "ÇALIŞTIRILABİLİR BETİKLER" "${EXECUTABLE_SCRIPTS[@]}"
        _write_file_section "SUID/SGID BİTLİ DOSYALAR" "${SUID_SGID_FILES[@]}"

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

# SHA-256 bütünlük doğrulama sonuçlarını zaman damgalı metin dosyasına kaydeder.
generate_integrity_report() {
    local target_dir="${1:-}"
    local baseline_file="${2:-}"
    local output_dir="${3:-$REPORT_DIR}"
    local now_epoch
    local timestamp
    local display_time
    local report_path
    local status_label

    if [[ ! -d "$output_dir" ]]; then
        if ! (umask 077 && mkdir -p -- "$output_dir") 2>/dev/null; then
            printf 'HATA: Rapor dizini oluşturulamadı: %s\n' "$output_dir" >&2
            _report_log "ERROR" "Rapor dizini oluşturulamadı: $output_dir"
            return 1
        fi
    fi

    now_epoch="$(date '+%s')"
    timestamp="$(date -d "@$now_epoch" '+%Y%m%d_%H%M%S')"
    display_time="$(date -d "@$now_epoch" '+%Y-%m-%d %H:%M:%S')"

    if ! report_path="$(_allocate_report_file "$output_dir" "$timestamp" "integrity_report")"; then
        printf 'HATA: Benzersiz bütünlük raporu oluşturulamadı: %s\n' "$output_dir" >&2
        _report_log "ERROR" "Benzersiz bütünlük raporu oluşturulamadı: $output_dir"
        return 1
    fi

    case "${INTEGRITY_STATUS:-ok}" in
        ok)
            status_label="Sağlam (değişiklik tespit edilmedi)"
            ;;
        changed)
            status_label="DEĞİŞİKLİK TESPİT EDİLDİ"
            ;;
        partial)
            status_label="Kısmi (erişim engelleri nedeniyle bazı dosyalar incelenemedi)"
            ;;
        *)
            status_label="Başarısız"
            ;;
    esac

    {
        printf 'PARDUS FILEGUARD - BÜTÜNLÜK DOĞRULAMA RAPORU\n'
        printf '%s\n\n' "========================================"
        printf 'Tarih: %s\n' "$display_time"
        printf 'Taranan dizin: %s\n' "$target_dir"
        printf 'Temel çizgi: %s\n' "$baseline_file"
        printf 'Bütünlük durumu: %s\n\n' "$status_label"
        printf 'ÖZET\n'
        printf '%s\n' "----------------------------------------"
        printf 'Doğrulanan (sağlam) dosyalar: %d\n' "${INTEGRITY_VERIFIED_COUNT:-0}"
        printf 'Değiştirilen dosyalar: %d\n' "${#INTEGRITY_MODIFIED_FILES[@]}"
        printf 'Silinen dosyalar: %d\n' "${#INTEGRITY_DELETED_FILES[@]}"
        printf 'Yeni eklenen dosyalar: %d\n' "${#INTEGRITY_ADDED_FILES[@]}"
        printf 'Erişim hataları: %d\n\n' "${#INTEGRITY_ACCESS_ERRORS[@]}"

        _write_plain_section "DEĞİŞTİRİLEN DOSYALAR" "${INTEGRITY_MODIFIED_FILES[@]}"
        _write_plain_section "SİLİNEN DOSYALAR" "${INTEGRITY_DELETED_FILES[@]}"
        _write_plain_section "YENİ EKLENEN DOSYALAR" "${INTEGRITY_ADDED_FILES[@]}"

        if [[ "${#INTEGRITY_ACCESS_ERRORS[@]}" -gt 0 ]]; then
            _write_plain_section "ERİŞİM HATALARI" "${INTEGRITY_ACCESS_ERRORS[@]}"
        fi
    } > "$report_path" 2>/dev/null || {
        printf 'HATA: Bütünlük raporuna yazılamadı: %s\n' "$report_path" >&2
        _report_log "ERROR" "Bütünlük raporuna yazılamadı: $report_path"
        rm -f -- "$report_path" 2>/dev/null
        return 1
    }

    LAST_REPORT_FILE="$report_path"
    _report_log "INFO" "Bütünlük raporu oluşturuldu: $LAST_REPORT_FILE"
    return 0
}

# İzin düzeltme veya şablon uygulama sonuçlarını zaman damgalı rapora kaydeder.
generate_permission_action_report() {
    local target_dir="${1:-}"
    local action_title="${2:-İzin İşlemi}"
    local mode="${3:-dry-run}"
    local output_dir="${4:-$REPORT_DIR}"
    local now_epoch
    local timestamp
    local display_time
    local report_path
    local mode_label
    local status_label
    local section_title

    if [[ ! -d "$output_dir" ]]; then
        if ! (umask 077 && mkdir -p -- "$output_dir") 2>/dev/null; then
            printf 'HATA: Rapor dizini oluşturulamadı: %s\n' "$output_dir" >&2
            _report_log "ERROR" "Rapor dizini oluşturulamadı: $output_dir"
            return 1
        fi
    fi

    now_epoch="$(date '+%s')"
    timestamp="$(date -d "@$now_epoch" '+%Y%m%d_%H%M%S')"
    display_time="$(date -d "@$now_epoch" '+%Y-%m-%d %H:%M:%S')"

    if ! report_path="$(_allocate_report_file "$output_dir" "$timestamp" "permission_action")"; then
        printf 'HATA: Benzersiz işlem raporu oluşturulamadı: %s\n' "$output_dir" >&2
        _report_log "ERROR" "Benzersiz işlem raporu oluşturulamadı: $output_dir"
        return 1
    fi

    if [[ "$mode" == "apply" ]]; then
        mode_label="Uygulama (apply)"
        section_title="DEĞİŞTİRİLEN ÖĞELER"
    else
        mode_label="Önizleme (dry-run - değişiklik yapılmadı)"
        section_title="DEĞİŞTİRİLECEK ÖĞELER (ÖNİZLEME)"
    fi

    case "${PERM_ACTION_STATUS:-ok}" in
        ok)
            status_label="Tamamlandı"
            ;;
        partial)
            status_label="Kısmi (bazı öğelerde erişim/değişiklik hatası oluştu)"
            ;;
        *)
            status_label="Başarısız"
            ;;
    esac

    {
        printf 'PARDUS FILEGUARD - İZİN YÖNETİMİ RAPORU\n'
        printf '%s\n\n' "========================================"
        printf 'Tarih: %s\n' "$display_time"
        printf 'Hedef dizin: %s\n' "$target_dir"
        printf 'İşlem: %s\n' "$action_title"
        printf 'Çalışma kipi: %s\n' "$mode_label"
        printf 'Durum: %s\n\n' "$status_label"
        printf 'ÖZET\n'
        printf '%s\n' "----------------------------------------"
        printf 'Etkilenen öğe sayısı: %d\n' "${#PERM_CHANGED_ITEMS[@]}"
        printf 'Değişiklik gerekmeyen/atlanan öğe sayısı: %d\n' "${PERM_SKIPPED_COUNT:-0}"
        printf 'Başarısız işlem sayısı: %d\n' "${#PERM_FAILED_ITEMS[@]}"
        printf 'Erişim hatası sayısı: %d\n\n' "${#SCAN_ACCESS_ERRORS[@]}"

        _write_plain_section "$section_title" "${PERM_CHANGED_ITEMS[@]}"

        if [[ "${#PERM_FAILED_ITEMS[@]}" -gt 0 ]]; then
            _write_plain_section "BAŞARISIZ İŞLEMLER" "${PERM_FAILED_ITEMS[@]}"
        fi

        if [[ "${#SCAN_ACCESS_ERRORS[@]}" -gt 0 ]]; then
            _write_plain_section "ERİŞİM HATALARI" "${SCAN_ACCESS_ERRORS[@]}"
        fi
    } > "$report_path" 2>/dev/null || {
        printf 'HATA: İşlem raporuna yazılamadı: %s\n' "$report_path" >&2
        _report_log "ERROR" "İşlem raporuna yazılamadı: $report_path"
        rm -f -- "$report_path" 2>/dev/null
        return 1
    }

    LAST_REPORT_FILE="$report_path"
    _report_log "INFO" "İzin yönetimi raporu oluşturuldu: $LAST_REPORT_FILE"
    return 0
}
