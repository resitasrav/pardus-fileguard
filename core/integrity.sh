#!/bin/bash

# Pardus FileGuard
# SHA-256 dosya bütünlük denetimi modülü (yalnızca okuma amaçlı)

: "${PROJECT_ROOT:=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)}"
: "${BASELINE_DIR:=$PROJECT_ROOT/reports/baselines}"
: "${BASELINE_PREFIX:=baseline}"

# Tek başına yüklendiğinde ortak tarama yardımcılarını hazırla
if ! declare -F validate_target_dir >/dev/null 2>&1; then
    # shellcheck source=core/permissions.sh
    source "$PROJECT_ROOT/core/permissions.sh"
fi

# Bütünlük denetimi dönüş kodları
INTEGRITY_EXIT_OK=0
INTEGRITY_EXIT_ERROR=1
INTEGRITY_EXIT_PARTIAL=2
INTEGRITY_EXIT_CHANGED=3

# Bütünlük denetimi sonuçları (CLI, TUI ve GUI tarafından ortak kullanılır)
INTEGRITY_MODIFIED_FILES=()
INTEGRITY_DELETED_FILES=()
INTEGRITY_ADDED_FILES=()
INTEGRITY_ACCESS_ERRORS=()
INTEGRITY_VERIFIED_COUNT=0
INTEGRITY_BASELINED_COUNT=0
INTEGRITY_STATUS="idle"
LAST_BASELINE_FILE=""

# Bütünlük hatalarını tekrar etmeden kaydeder.
_record_integrity_error() {
    local err_msg="$1"
    local existing

    for existing in "${INTEGRITY_ACCESS_ERRORS[@]}"; do
        if [[ "$existing" == "$err_msg" ]]; then
            return 0
        fi
    done

    INTEGRITY_ACCESS_ERRORS+=("$err_msg")
    printf 'UYARI: %s\n' "$err_msg" >&2
    _perm_log "WARN" "$err_msg"
}

# Dizin yolunun sonundaki gereksiz '/' karakterlerini temizler.
_normalize_dir_prefix() {
    local dir="$1"

    while [[ "$dir" != "/" && "$dir" == */ ]]; do
        dir="${dir%/}"
    done
    printf '%s' "$dir"
}

# Dosya yolunu taranan kök dizine göre göreli yola çevirir.
_to_relative_path() {
    local base_dir="$1"
    local full_path="$2"

    if [[ "$base_dir" == "/" ]]; then
        printf '%s' "${full_path#/}"
    else
        printf '%s' "${full_path#"$base_dir"/}"
    fi
}

# Bir dosyanın SHA-256 özetini hesaplar.
_compute_sha256() {
    local file_path="$1"
    local output
    local digest

    if ! output="$(LC_ALL=C sha256sum -- "$file_path" 2>/dev/null)"; then
        return 1
    fi

    digest="${output%% *}"
    digest="${digest#\\}"
    printf '%s' "$digest"
    return 0
}

# sha256sum aracının sistemde kurulu olduğunu doğrular.
_require_sha256sum() {
    if ! command -v sha256sum >/dev/null 2>&1; then
        printf 'HATA: sha256sum aracı bulunamadı.\n' >&2
        _perm_log "ERROR" "sha256sum aracı bulunamadı."
        return 1
    fi
    return 0
}

# Aynı saniyede çakışmayan, 600 izinli temel çizgi dosyası ayırır.
_allocate_baseline_file() {
    local output_dir="$1"
    local timestamp="$2"
    local seq=0
    local candidate

    while [[ "$seq" -le 999 ]]; do
        if [[ "$seq" -eq 0 ]]; then
            candidate="$output_dir/${BASELINE_PREFIX}_${timestamp}.sha256"
        else
            candidate="$output_dir/${BASELINE_PREFIX}_${timestamp}_${seq}.sha256"
        fi

        if (umask 077 && set -C && : > "$candidate") 2>/dev/null; then
            printf '%s' "$candidate"
            return 0
        fi
        seq=$((seq + 1))
    done

    return 1
}

# Hedef dizindeki tüm normal dosyalar için SHA-256 temel çizgisi (baseline) oluşturur.
# Dönüş kodları: 0 = tam, 2 = kısmi (okunamayan dosya/dizin var), 1 = hata.
create_integrity_baseline() {
    local target_dir="${1:-}"
    local custom_output="${2:-}"
    local search_dir
    local norm_dir
    local out_file
    local err_file
    local list_file
    local find_rc=0
    local err_rc=0
    local now_epoch
    local timestamp
    local display_time
    local baseline_path
    local baseline_parent
    local file_path
    local rel_path
    local digest
    local prev_err

    INTEGRITY_ACCESS_ERRORS=()
    INTEGRITY_BASELINED_COUNT=0
    INTEGRITY_STATUS="error"
    LAST_BASELINE_FILE=""

    _require_sha256sum || return "$INTEGRITY_EXIT_ERROR"
    validate_target_dir "$target_dir" || return "$INTEGRITY_EXIT_ERROR"

    _perm_log "INFO" "SHA-256 temel çizgi oluşturma başlatıldı: $target_dir"

    now_epoch="$(date '+%s')"
    timestamp="$(date -d "@$now_epoch" '+%Y%m%d_%H%M%S')"
    display_time="$(date -d "@$now_epoch" '+%Y-%m-%d %H:%M:%S')"

    if [[ -n "$custom_output" ]]; then
        baseline_parent="$(dirname -- "$custom_output")"
        if [[ ! -d "$baseline_parent" ]]; then
            if ! (umask 077 && mkdir -p -- "$baseline_parent") 2>/dev/null; then
                printf 'HATA: Temel çizgi dizini oluşturulamadı: %s\n' "$baseline_parent" >&2
                _perm_log "ERROR" "Temel çizgi dizini oluşturulamadı: $baseline_parent"
                return "$INTEGRITY_EXIT_ERROR"
            fi
        fi
        if ! (umask 077 && : > "$custom_output") 2>/dev/null; then
            printf 'HATA: Temel çizgi dosyasına yazılamadı: %s\n' "$custom_output" >&2
            _perm_log "ERROR" "Temel çizgi dosyasına yazılamadı: $custom_output"
            return "$INTEGRITY_EXIT_ERROR"
        fi
        baseline_path="$custom_output"
    else
        if [[ ! -d "$BASELINE_DIR" ]]; then
            if ! (umask 077 && mkdir -p -- "$BASELINE_DIR") 2>/dev/null; then
                printf 'HATA: Temel çizgi dizini oluşturulamadı: %s\n' "$BASELINE_DIR" >&2
                _perm_log "ERROR" "Temel çizgi dizini oluşturulamadı: $BASELINE_DIR"
                return "$INTEGRITY_EXIT_ERROR"
            fi
        fi
        if ! baseline_path="$(_allocate_baseline_file "$BASELINE_DIR" "$timestamp")"; then
            printf 'HATA: Benzersiz temel çizgi dosyası oluşturulamadı: %s\n' "$BASELINE_DIR" >&2
            _perm_log "ERROR" "Benzersiz temel çizgi dosyası oluşturulamadı: $BASELINE_DIR"
            return "$INTEGRITY_EXIT_ERROR"
        fi
    fi

    search_dir="$(_safe_find_path "$target_dir")"
    norm_dir="$(_normalize_dir_prefix "$search_dir")"

    out_file="$(_create_temp_file)" || return "$INTEGRITY_EXIT_ERROR"
    err_file="$(_create_temp_file)" || {
        _remove_temp_file "$out_file"
        return "$INTEGRITY_EXIT_ERROR"
    }
    list_file="$(_create_temp_file)" || {
        _remove_temp_file "$out_file"
        _remove_temp_file "$err_file"
        return "$INTEGRITY_EXIT_ERROR"
    }

    find -H "$norm_dir" -type f -print0 >"$out_file" 2>"$err_file" || find_rc=$?
    LC_ALL=C sort -z "$out_file" >"$list_file"

    # find hatalarını kontrol et
    SCAN_ACCESS_ERRORS=()
    _process_find_errors "$err_file" "$find_rc" || err_rc=$?
    for prev_err in "${SCAN_ACCESS_ERRORS[@]}"; do
        INTEGRITY_ACCESS_ERRORS+=("$prev_err")
    done

    if [[ "$err_rc" -eq "$SCAN_EXIT_ERROR" ]]; then
        _remove_temp_file "$out_file"
        _remove_temp_file "$err_file"
        _remove_temp_file "$list_file"
        rm -f -- "$baseline_path" 2>/dev/null
        return "$INTEGRITY_EXIT_ERROR"
    fi

    {
        printf '# PARDUS FILEGUARD - SHA-256 TEMEL ÇİZGİ (BASELINE)\n'
        printf '# Tarih: %s\n' "$display_time"
        printf '# Dizin: %s\n' "$target_dir"
    } > "$baseline_path"

    while IFS= read -r -d '' file_path; do
        if [[ ! -r "$file_path" ]]; then
            _record_integrity_error "Dosya okunamadı (erişim izni yok): $file_path"
            continue
        fi

        if ! digest="$(_compute_sha256 "$file_path")"; then
            _record_integrity_error "SHA-256 hesaplanamadı: $file_path"
            continue
        fi

        rel_path="$(_to_relative_path "$norm_dir" "$file_path")"
        printf '%s  %s\n' "$digest" "$rel_path" >> "$baseline_path"
        INTEGRITY_BASELINED_COUNT=$((INTEGRITY_BASELINED_COUNT + 1))
    done < "$list_file"

    _remove_temp_file "$out_file"
    _remove_temp_file "$err_file"
    _remove_temp_file "$list_file"

    LAST_BASELINE_FILE="$baseline_path"

    if [[ "$err_rc" -eq "$SCAN_EXIT_PARTIAL" || "${#INTEGRITY_ACCESS_ERRORS[@]}" -gt 0 ]]; then
        INTEGRITY_STATUS="partial"
        _perm_log "WARN" "Temel çizgi kısmi oluşturuldu: $LAST_BASELINE_FILE (durum=$INTEGRITY_STATUS, dosya=$INTEGRITY_BASELINED_COUNT, hata=${#INTEGRITY_ACCESS_ERRORS[@]})"
        return "$INTEGRITY_EXIT_PARTIAL"
    fi

    INTEGRITY_STATUS="ok"
    _perm_log "INFO" "Temel çizgi oluşturuldu: $LAST_BASELINE_FILE (durum=$INTEGRITY_STATUS, dosya=$INTEGRITY_BASELINED_COUNT)"
    return "$INTEGRITY_EXIT_OK"
}

# Hedef dizindeki dosyaları daha önce oluşturulan SHA-256 temel çizgisiyle karşılaştırır.
# Dönüş kodları: 0 = sağlam, 3 = değişiklik tespit edildi, 2 = kısmi, 1 = hata.
verify_integrity() {
    local target_dir="${1:-}"
    local baseline_file="${2:-}"
    local search_dir
    local norm_dir
    local out_file
    local err_file
    local list_file
    local find_rc=0
    local err_rc=0
    local line
    local hash
    local rel_path
    local file_path
    local current_hash
    local prev_err
    local invalid_lines=0
    local -A expected_hashes=()
    local -A seen_files=()

    INTEGRITY_MODIFIED_FILES=()
    INTEGRITY_DELETED_FILES=()
    INTEGRITY_ADDED_FILES=()
    INTEGRITY_ACCESS_ERRORS=()
    INTEGRITY_VERIFIED_COUNT=0
    INTEGRITY_STATUS="error"

    _require_sha256sum || return "$INTEGRITY_EXIT_ERROR"
    validate_target_dir "$target_dir" || return "$INTEGRITY_EXIT_ERROR"

    if [[ -z "$baseline_file" ]]; then
        printf 'HATA: Temel çizgi (baseline) dosyası belirtilmedi.\n' >&2
        _perm_log "ERROR" "Temel çizgi dosyası belirtilmedi."
        return "$INTEGRITY_EXIT_ERROR"
    fi

    if [[ ! -f "$baseline_file" || ! -r "$baseline_file" ]]; then
        printf 'HATA: Temel çizgi dosyası bulunamadı veya okunamıyor: %s\n' "$baseline_file" >&2
        _perm_log "ERROR" "Temel çizgi dosyası okunamıyor: $baseline_file"
        return "$INTEGRITY_EXIT_ERROR"
    fi

    # 1. Temel çizgi dosyasını belleğe yükle
    while IFS= read -r line; do
        [[ -z "$line" || "$line" == \#* ]] && continue
        if [[ "$line" =~ ^[0-9a-fA-F]{64}\ \ .+$ ]]; then
            hash="${line:0:64}"
            rel_path="${line:66}"
            expected_hashes["$rel_path"]="$hash"
        else
            invalid_lines=$((invalid_lines + 1))
        fi
    done < "$baseline_file"

    if [[ "$invalid_lines" -gt 0 ]]; then
        printf 'HATA: Temel çizgi dosyası bozuk biçimde (%d geçersiz satır): %s\n' "$invalid_lines" "$baseline_file" >&2
        _perm_log "ERROR" "Bozuk temel çizgi dosyası: $baseline_file ($invalid_lines geçersiz satır)"
        return "$INTEGRITY_EXIT_ERROR"
    fi

    _perm_log "INFO" "Bütünlük doğrulaması başlatıldı: $target_dir (temel çizgi: $baseline_file)"

    search_dir="$(_safe_find_path "$target_dir")"
    norm_dir="$(_normalize_dir_prefix "$search_dir")"

    out_file="$(_create_temp_file)" || return "$INTEGRITY_EXIT_ERROR"
    err_file="$(_create_temp_file)" || {
        _remove_temp_file "$out_file"
        return "$INTEGRITY_EXIT_ERROR"
    }
    list_file="$(_create_temp_file)" || {
        _remove_temp_file "$out_file"
        _remove_temp_file "$err_file"
        return "$INTEGRITY_EXIT_ERROR"
    }

    find -H "$norm_dir" -type f -print0 >"$out_file" 2>"$err_file" || find_rc=$?
    LC_ALL=C sort -z "$out_file" >"$list_file"

    SCAN_ACCESS_ERRORS=()
    _process_find_errors "$err_file" "$find_rc" || err_rc=$?
    for prev_err in "${SCAN_ACCESS_ERRORS[@]}"; do
        INTEGRITY_ACCESS_ERRORS+=("$prev_err")
    done

    if [[ "$err_rc" -eq "$SCAN_EXIT_ERROR" ]]; then
        _remove_temp_file "$out_file"
        _remove_temp_file "$err_file"
        _remove_temp_file "$list_file"
        return "$INTEGRITY_EXIT_ERROR"
    fi

    # 2. Mevcut dosyaları temel çizgiyle karşılaştır
    while IFS= read -r -d '' file_path; do
        rel_path="$(_to_relative_path "$norm_dir" "$file_path")"

        if [[ -n "${expected_hashes["$rel_path"]+x}" ]]; then
            seen_files["$rel_path"]=1
            if [[ ! -r "$file_path" ]]; then
                _record_integrity_error "Dosya okunamadı (erişim izni yok): $file_path"
                continue
            fi

            if ! current_hash="$(_compute_sha256 "$file_path")"; then
                _record_integrity_error "SHA-256 hesaplanamadı: $file_path"
                continue
            fi

            if [[ "$current_hash" == "${expected_hashes["$rel_path"]}" ]]; then
                INTEGRITY_VERIFIED_COUNT=$((INTEGRITY_VERIFIED_COUNT + 1))
            else
                INTEGRITY_MODIFIED_FILES+=("$rel_path")
            fi
        else
            INTEGRITY_ADDED_FILES+=("$rel_path")
        fi
    done < "$list_file"

    # 3. Temel çizgide olup diskte bulunamayan (silinmiş) dosyaları bul
    for rel_path in "${!expected_hashes[@]}"; do
        if [[ -z "${seen_files["$rel_path"]+x}" ]]; then
            INTEGRITY_DELETED_FILES+=("$rel_path")
        fi
    done

    _remove_temp_file "$out_file"
    _remove_temp_file "$err_file"
    _remove_temp_file "$list_file"

    if [[ "${#INTEGRITY_MODIFIED_FILES[@]}" -gt 0 \
        || "${#INTEGRITY_DELETED_FILES[@]}" -gt 0 \
        || "${#INTEGRITY_ADDED_FILES[@]}" -gt 0 ]]; then
        INTEGRITY_STATUS="changed"
        _perm_log "WARN" "Bütünlük değişikliği tespit edildi: $target_dir (durum=$INTEGRITY_STATUS, sağlam=$INTEGRITY_VERIFIED_COUNT, değişen=${#INTEGRITY_MODIFIED_FILES[@]}, silinen=${#INTEGRITY_DELETED_FILES[@]}, eklenen=${#INTEGRITY_ADDED_FILES[@]}, hata=${#INTEGRITY_ACCESS_ERRORS[@]})"
        return "$INTEGRITY_EXIT_CHANGED"
    fi

    if [[ "$err_rc" -eq "$SCAN_EXIT_PARTIAL" || "${#INTEGRITY_ACCESS_ERRORS[@]}" -gt 0 ]]; then
        INTEGRITY_STATUS="partial"
        _perm_log "WARN" "Bütünlük doğrulaması kısmi tamamlandı: $target_dir (durum=$INTEGRITY_STATUS, sağlam=$INTEGRITY_VERIFIED_COUNT, hata=${#INTEGRITY_ACCESS_ERRORS[@]})"
        return "$INTEGRITY_EXIT_PARTIAL"
    fi

    INTEGRITY_STATUS="ok"
    _perm_log "INFO" "Bütünlük doğrulaması başarılı: $target_dir (durum=$INTEGRITY_STATUS, sağlam=$INTEGRITY_VERIFIED_COUNT)"
    return "$INTEGRITY_EXIT_OK"
}
