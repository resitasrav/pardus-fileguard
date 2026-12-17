#!/bin/bash

# Pardus FileGuard
# zenity tabanlı grafik arayüz (GUI) modülü

GUI_TITLE="Pardus FileGuard"

# zenity kurulumunu ve grafik oturumu kontrol eder.
_gui_check_deps() {
    if ! command -v zenity >/dev/null 2>&1; then
        printf 'HATA: zenity aracı bulunamadı.\n' >&2
        printf 'Kurulum için: sudo apt install zenity\n' >&2
        return 1
    fi

    if [[ -z "${FILEGUARD_FORCE_GUI:-}" && -z "${DISPLAY:-}" && -z "${WAYLAND_DISPLAY:-}" ]]; then
        printf 'HATA: Grafik oturumu (DISPLAY veya WAYLAND_DISPLAY) bulunamadı. Terminal için --tui veya --cli kullanın.\n' >&2
        return 1
    fi

    return 0
}

_gui_info() {
    local title="$1"
    local text="$2"

    zenity --info --no-markup --title="$title" --text="$text" --width=480 2>/dev/null || true
}

_gui_error() {
    local title="$1"
    local text="$2"

    zenity --error --no-markup --title="$title" --text="$text" --width=480 2>/dev/null || true
}

_gui_question() {
    local title="$1"
    local question="$2"

    zenity --question --no-markup --title="$title" --text="$question" --width=480 2>/dev/null
}

_gui_text_file() {
    local title="$1"
    local file_path="$2"

    zenity --text-info --title="$title" --filename="$file_path" --width=760 --height=520 2>/dev/null || true
}

_gui_select_dir() {
    local title="$1"

    zenity --file-selection --directory --title="$title" --filename="${PWD}/" 2>/dev/null
}

_gui_select_file() {
    local title="$1"
    local start_dir="${2:-$PWD}"

    zenity --file-selection --title="$title" --filename="${start_dir}/" 2>/dev/null
}

_gui_show_error_file() {
    local title="$1"
    local err_file="$2"
    local fallback_msg="$3"
    local err_text=""

    if [[ -s "$err_file" ]]; then
        err_text="$(cat -- "$err_file")"
    else
        err_text="$fallback_msg"
    fi

    _gui_error "$title" "$err_text"
}

# Yeni kullanıcılar için hangi işlemin ne zaman kullanılacağını açıklar.
_gui_action_guide() {
    _gui_info "$GUI_TITLE - Başlangıç Rehberi" "Önerilen başlangıç: Güvenlik taraması
Seçtiğiniz dizini inceler, rapor üretir ve dosya izinlerini değiştirmez.

İzin sorunu bulursanız: Önce düzeltme önizlemesini inceleyin. Değişiklik yalnızca ayrıca onay verdiğinizde uygulanır.

Dosya değişikliklerini izlemek için:
1. Bütünlük kaydı oluşturun (SHA-256).
2. Daha sonra aynı dizini bu kayıtla karşılaştırın.

Raporlar ve işlem kayıtları menüden tekrar açılabilir. Zamanlanmış tarama, seçtiğiniz sıklıkta salt-okunur tarama çalıştırır."
}

# 1) Dizin İzin Taraması
_gui_action_scan() {
    local target_dir
    local err_tmp
    local scan_rc=0

    target_dir="$(_gui_select_dir "$GUI_TITLE - Taranacak Dizini Seçin")" || return 0
    [[ -z "$target_dir" ]] && return 0

    err_tmp="$(_create_temp_file)" || return 1

    run_permission_scan "$target_dir" 2>"$err_tmp" || scan_rc=$?
    if [[ "$scan_rc" -eq "$SCAN_EXIT_ERROR" ]]; then
        _gui_show_error_file "$GUI_TITLE - Hata" "$err_tmp" "Tarama başarısız oldu."
        _remove_temp_file "$err_tmp"
        return 0
    fi

    if generate_scan_report "$target_dir" 2>>"$err_tmp"; then
        _gui_text_file "$GUI_TITLE - Tarama Raporu" "$LAST_REPORT_FILE"
    else
        _gui_show_error_file "$GUI_TITLE - Rapor Hatası" "$err_tmp" "Rapor oluşturulamadı."
    fi

    _remove_temp_file "$err_tmp"
}

# 2) Herkese Yazılabilir Dosyaları Düzeltme (önce önizleme, onaylı uygulama)
_gui_action_fix() {
    local target_dir
    local err_tmp
    local fix_rc=0

    target_dir="$(_gui_select_dir "$GUI_TITLE - İzin Düzeltilecek Dizini Seçin")" || return 0
    [[ -z "$target_dir" ]] && return 0

    err_tmp="$(_create_temp_file)" || return 1

    fix_world_writable "$target_dir" "dry-run" 2>"$err_tmp" || fix_rc=$?
    if [[ "$fix_rc" -eq "$SCAN_EXIT_ERROR" ]]; then
        _gui_show_error_file "$GUI_TITLE - Hata" "$err_tmp" "Önizleme başarısız oldu."
        _remove_temp_file "$err_tmp"
        return 0
    fi

    generate_permission_action_report "$target_dir" "Herkese yazılabilir dosyaları düzeltme (o-w)" "dry-run" 2>>"$err_tmp" || true
    if [[ -n "${LAST_REPORT_FILE:-}" && -f "$LAST_REPORT_FILE" ]]; then
        _gui_text_file "$GUI_TITLE - Düzeltme Önizlemesi" "$LAST_REPORT_FILE"
    fi

    if [[ "${#PERM_CHANGED_ITEMS[@]}" -eq 0 ]]; then
        _gui_info "$GUI_TITLE - Bilgi" "Düzeltilecek herkese yazılabilir dosya bulunamadı."
        _remove_temp_file "$err_tmp"
        return 0
    fi

    if _gui_question "$GUI_TITLE - Onay" "Toplam ${#PERM_CHANGED_ITEMS[@]} dosyadan diğerlerinin yazma izni (o-w) kaldırılsın mı?"; then
        fix_rc=0
        : > "$err_tmp"
        fix_world_writable "$target_dir" "apply" 2>"$err_tmp" || fix_rc=$?
        if [[ "$fix_rc" -eq "$SCAN_EXIT_ERROR" ]]; then
            _gui_show_error_file "$GUI_TITLE - Hata" "$err_tmp" "İzin düzeltme başarısız oldu."
        else
            generate_permission_action_report "$target_dir" "Herkese yazılabilir dosyaları düzeltme (o-w)" "apply" 2>>"$err_tmp" || true
            if [[ -n "${LAST_REPORT_FILE:-}" && -f "$LAST_REPORT_FILE" ]]; then
                _gui_text_file "$GUI_TITLE - Uygulama Raporu" "$LAST_REPORT_FILE"
            fi
        fi
    else
        _gui_info "$GUI_TITLE - İptal" "İşlem iptal edildi. Dosya izinlerinde değişiklik yapılmadı."
    fi

    _remove_temp_file "$err_tmp"
}

# 3) Güvenli İzin Şablonu Uygulama (önce önizleme, onaylı uygulama)
_gui_action_template() {
    local target_dir
    local template_name
    local err_tmp
    local tpl_rc=0

    target_dir="$(_gui_select_dir "$GUI_TITLE - Şablon Uygulanacak Dizini Seçin")" || return 0
    [[ -z "$target_dir" ]] && return 0

    template_name="$(zenity --list --radiolist \
        --title="$GUI_TITLE - Şablon Seçimi" \
        --text="Uygulanacak güvenli izin şablonunu seçin:" \
        --width=560 --height=260 \
        --column="Seç" --column="Şablon" --column="Açıklama" \
        TRUE  "standard" "Standart (Dizin: 755, Dosya: 644, Betik: 755)" \
        FALSE "strict"   "Sıkı (Dizin: 700, Dosya: 600, Betik: 700)" \
        FALSE "shared"   "Paylaşımlı (Dizin: 750, Dosya: 640, Betik: 750)" \
        2>/dev/null)" || return 0
    [[ -z "$template_name" ]] && return 0

    err_tmp="$(_create_temp_file)" || return 1

    apply_permission_template "$target_dir" "$template_name" "dry-run" 2>"$err_tmp" || tpl_rc=$?
    if [[ "$tpl_rc" -eq "$SCAN_EXIT_ERROR" ]]; then
        _gui_show_error_file "$GUI_TITLE - Hata" "$err_tmp" "Şablon önizlemesi başarısız oldu."
        _remove_temp_file "$err_tmp"
        return 0
    fi

    generate_permission_action_report "$target_dir" "Güvenli izin şablonu: $template_name" "dry-run" 2>>"$err_tmp" || true
    if [[ -n "${LAST_REPORT_FILE:-}" && -f "$LAST_REPORT_FILE" ]]; then
        _gui_text_file "$GUI_TITLE - Şablon Önizlemesi ($template_name)" "$LAST_REPORT_FILE"
    fi

    if [[ "${#PERM_CHANGED_ITEMS[@]}" -eq 0 ]]; then
        _gui_info "$GUI_TITLE - Bilgi" "Tüm dosya ve dizinler zaten '$template_name' şablonuna uygun."
        _remove_temp_file "$err_tmp"
        return 0
    fi

    if _gui_question "$GUI_TITLE - Onay" "Toplam ${#PERM_CHANGED_ITEMS[@]} öğeye '$template_name' şablonu uygulansın mı?"; then
        tpl_rc=0
        : > "$err_tmp"
        apply_permission_template "$target_dir" "$template_name" "apply" 2>"$err_tmp" || tpl_rc=$?
        if [[ "$tpl_rc" -eq "$SCAN_EXIT_ERROR" ]]; then
            _gui_show_error_file "$GUI_TITLE - Hata" "$err_tmp" "Şablon uygulanamadı."
        else
            generate_permission_action_report "$target_dir" "Güvenli izin şablonu: $template_name" "apply" 2>>"$err_tmp" || true
            if [[ -n "${LAST_REPORT_FILE:-}" && -f "$LAST_REPORT_FILE" ]]; then
                _gui_text_file "$GUI_TITLE - Şablon Raporu ($template_name)" "$LAST_REPORT_FILE"
            fi
        fi
    else
        _gui_info "$GUI_TITLE - İptal" "İşlem iptal edildi. Dosya izinlerinde değişiklik yapılmadı."
    fi

    _remove_temp_file "$err_tmp"
}

# 4) SHA-256 Temel Çizgi Oluşturma
_gui_action_baseline() {
    local target_dir
    local err_tmp
    local base_rc=0
    local msg

    target_dir="$(_gui_select_dir "$GUI_TITLE - SHA-256 Temel Çizgi Dizini Seçin")" || return 0
    [[ -z "$target_dir" ]] && return 0

    err_tmp="$(_create_temp_file)" || return 1

    create_integrity_baseline "$target_dir" "" 2>"$err_tmp" || base_rc=$?
    if [[ "$base_rc" -eq "$INTEGRITY_EXIT_ERROR" ]]; then
        _gui_show_error_file "$GUI_TITLE - Hata" "$err_tmp" "Temel çizgi oluşturulamadı."
        _remove_temp_file "$err_tmp"
        return 0
    fi

    msg="Taranan dizin: ${target_dir}
Kaydedilen dosya sayısı: ${INTEGRITY_BASELINED_COUNT}
Temel çizgi dosyası:
${LAST_BASELINE_FILE}"

    if [[ "$base_rc" -eq "$INTEGRITY_EXIT_PARTIAL" ]]; then
        msg="${msg}

UYARI: Bazı dosya veya dizinlere erişilemediği için kısmi oluşturuldu."
    fi

    _gui_info "$GUI_TITLE - Temel Çizgi Hazır" "$msg"
    _remove_temp_file "$err_tmp"
}

# 5) SHA-256 Bütünlük Doğrulama
_gui_action_verify() {
    local target_dir
    local start_base_dir
    local baseline_file
    local err_tmp
    local verify_rc=0

    target_dir="$(_gui_select_dir "$GUI_TITLE - Doğrulanacak Dizini Seçin")" || return 0
    [[ -z "$target_dir" ]] && return 0

    start_base_dir="$PWD"
    if [[ -d "${BASELINE_DIR:-}" ]]; then
        start_base_dir="$BASELINE_DIR"
    fi

    baseline_file="$(_gui_select_file "$GUI_TITLE - Temel Çizgi (.sha256) Dosyasını Seçin" "$start_base_dir")" || return 0
    [[ -z "$baseline_file" ]] && return 0

    err_tmp="$(_create_temp_file)" || return 1

    verify_integrity "$target_dir" "$baseline_file" 2>"$err_tmp" || verify_rc=$?
    if [[ "$verify_rc" -eq "$INTEGRITY_EXIT_ERROR" ]]; then
        _gui_show_error_file "$GUI_TITLE - Hata" "$err_tmp" "Bütünlük doğrulaması başarısız oldu."
        _remove_temp_file "$err_tmp"
        return 0
    fi

    if generate_integrity_report "$target_dir" "$baseline_file" 2>>"$err_tmp"; then
        _gui_text_file "$GUI_TITLE - Bütünlük Raporu" "$LAST_REPORT_FILE"
    else
        _gui_show_error_file "$GUI_TITLE - Rapor Hatası" "$err_tmp" "Bütünlük raporu oluşturulamadı."
    fi

    _remove_temp_file "$err_tmp"
}

# 6) Son Raporları Görüntüleme
_gui_action_reports() {
    local rows=()
    local line
    local count=0
    local selected_path

    if [[ ! -d "${REPORT_DIR:-}" ]]; then
        _gui_info "$GUI_TITLE - Raporlar" "Henüz oluşturulmuş rapor bulunamadı."
        return 0
    fi

    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        rows+=("$(basename -- "$line")" "$line")
        count=$((count + 1))
        [[ "$count" -ge 20 ]] && break
    done < <(find "$REPORT_DIR" -maxdepth 1 -type f -name '*.txt' -printf '%T@ %p\n' 2>/dev/null | sort -rn | cut -d' ' -f2-)

    if [[ "$count" -eq 0 ]]; then
        _gui_info "$GUI_TITLE - Raporlar" "Henüz oluşturulmuş rapor bulunamadı."
        return 0
    fi

    selected_path="$(zenity --list \
        --title="$GUI_TITLE - Son Raporlar" \
        --text="Görüntülemek istediğiniz raporu seçin:" \
        --width=680 --height=400 \
        --print-column=2 --hide-column=2 \
        --column="Rapor Adı" --column="Yol" \
        "${rows[@]}" 2>/dev/null)" || return 0

    if [[ -n "$selected_path" && -f "$selected_path" ]]; then
        _gui_text_file "$GUI_TITLE - $(basename -- "$selected_path")" "$selected_path"
    fi
}

# 7) Log Kayıtlarını Görüntüleme
_gui_action_logs() {
    local log_file
    local view_tmp

    log_file="$(_resolve_log_file)"
    if [[ ! -s "$log_file" ]]; then
        _gui_info "$GUI_TITLE - Loglar" "Henüz log kaydı bulunamadı: $log_file"
        return 0
    fi

    view_tmp="$(_create_temp_file)" || return 1
    tail -n 100 -- "$log_file" > "$view_tmp"
    _gui_text_file "$GUI_TITLE - Son Log Kayıtları" "$view_tmp"
    _remove_temp_file "$view_tmp"
}

# 8) Zamanlanmış Tarama (Cron) Yönetimi
_gui_action_cron() {
    local sub_choice
    local target_dir
    local schedule
    local err_tmp
    local view_tmp
    local job

    sub_choice="$(zenity --list \
        --title="$GUI_TITLE - Zamanlanmış Tarama (Cron)" \
        --text="Cron yönetim işlemini seçin:" \
        --width=540 --height=260 \
        --print-column=1 --hide-column=1 \
        --column="Kod" --column="İşlem" \
        "list"   "Kayıtlı FileGuard cron görevlerini listele" \
        "add"    "Yeni zamanlanmış tarama görevi ekle" \
        "remove" "Tüm FileGuard cron görevlerini kaldır" \
        2>/dev/null)" || return 0

    case "$sub_choice" in
        list)
            err_tmp="$(_create_temp_file)" || return 1
            if ! cron_list_jobs 2>"$err_tmp"; then
                _gui_show_error_file "$GUI_TITLE - Cron Hatası" "$err_tmp" "Cron görevleri okunamadı."
                _remove_temp_file "$err_tmp"
                return 0
            fi
            _remove_temp_file "$err_tmp"

            if [[ "${#CRON_JOBS[@]}" -eq 0 ]]; then
                _gui_info "$GUI_TITLE - Cron Görevleri" "Kayıtlı Pardus FileGuard cron görevi bulunamadı."
            else
                view_tmp="$(_create_temp_file)" || return 1
                {
                    printf 'Kayıtlı Pardus FileGuard Cron Görevleri (%d)\n' "${#CRON_JOBS[@]}"
                    printf '%s\n\n' "----------------------------------------"
                    for job in "${CRON_JOBS[@]}"; do
                        printf '  - %s\n' "$job"
                    done
                } > "$view_tmp"
                _gui_text_file "$GUI_TITLE - Cron Görevleri" "$view_tmp"
                _remove_temp_file "$view_tmp"
            fi
            ;;
        add)
            target_dir="$(_gui_select_dir "$GUI_TITLE - Otomatik Taranacak Dizini Seçin")" || return 0
            [[ -z "$target_dir" ]] && return 0

            schedule="$(zenity --list --radiolist \
                --title="$GUI_TITLE - Cron Zamanlama" \
                --text="Tarama sıklığını seçin:" \
                --width=520 --height=260 \
                --column="Seç" --column="Sıklık" --column="Açıklama" \
                TRUE  "daily"  "Günlük (her gece 03:00)" \
                FALSE "hourly" "Saatlik (her saat başı)" \
                FALSE "weekly" "Haftalık (Pazar 03:00)" \
                2>/dev/null)" || return 0
            [[ -z "$schedule" ]] && return 0

            err_tmp="$(_create_temp_file)" || return 1
            if cron_add_job "$target_dir" "$schedule" >"$err_tmp" 2>&1; then
                _gui_info "$GUI_TITLE - Cron Eklendi" "Zamanlanmış tarama eklendi:
Dizin: ${target_dir}
Sıklık: ${schedule}"
            else
                _gui_show_error_file "$GUI_TITLE - Cron Hatası" "$err_tmp" "Cron görevi eklenemedi."
            fi
            _remove_temp_file "$err_tmp"
            ;;
        remove)
            if _gui_question "$GUI_TITLE - Cron Kaldırma Onayı" "Tüm Pardus FileGuard cron görevleri kaldırılsın mı? (Diğer cron görevlerinize dokunulmaz.)"; then
                err_tmp="$(_create_temp_file)" || return 1
                if cron_remove_jobs 2>"$err_tmp"; then
                    _gui_info "$GUI_TITLE - Cron" "Pardus FileGuard cron görevleri kaldırıldı."
                else
                    _gui_show_error_file "$GUI_TITLE - Cron Hatası" "$err_tmp" "Cron görevleri kaldırılamadı."
                fi
                _remove_temp_file "$err_tmp"
            fi
            ;;
    esac
}

# Sahiplik Yönetimi (önce önizleme, onaylı uygulama)
_gui_action_chown() {
    local target_dir
    local owner_spec
    local err_tmp
    local chown_rc=0

    target_dir="$(_gui_select_dir "$GUI_TITLE - Sahipliği Düzenlenecek Dizini Seçin")" || return 0
    [[ -z "$target_dir" ]] && return 0

    owner_spec="$(zenity --entry \
        --title="$GUI_TITLE - Hedef Sahip" \
        --text="Yeni sahiplik bilgisini girin (ör. kullanici, kullanici:grup veya :grup):" \
        --entry-text="$(id -un):$(id -gn)" \
        --width=460 2>/dev/null)" || return 0
    [[ -z "$owner_spec" ]] && return 0

    err_tmp="$(_create_temp_file)" || return 1

    change_ownership "$target_dir" "$owner_spec" "dry-run" 2>"$err_tmp" || chown_rc=$?
    if [[ "$chown_rc" -eq "$SCAN_EXIT_ERROR" ]]; then
        _gui_show_error_file "$GUI_TITLE - Hata" "$err_tmp" "Sahiplik önizlemesi başarısız oldu."
        _remove_temp_file "$err_tmp"
        return 0
    fi

    generate_permission_action_report "$target_dir" "Sahiplik değişikliği: $owner_spec" "dry-run" 2>>"$err_tmp" || true
    if [[ -n "${LAST_REPORT_FILE:-}" && -f "$LAST_REPORT_FILE" ]]; then
        _gui_text_file "$GUI_TITLE - Sahiplik Önizlemesi" "$LAST_REPORT_FILE"
    fi

    if [[ "${#PERM_CHANGED_ITEMS[@]}" -eq 0 ]]; then
        _gui_info "$GUI_TITLE - Bilgi" "Tüm dosya ve dizinler zaten '$owner_spec' sahipliğinde."
        _remove_temp_file "$err_tmp"
        return 0
    fi

    if _gui_question "$GUI_TITLE - Onay" "Toplam ${#PERM_CHANGED_ITEMS[@]} öğenin sahipliği '$owner_spec' olarak değiştirilsin mi?"; then
        chown_rc=0
        : > "$err_tmp"
        change_ownership "$target_dir" "$owner_spec" "apply" 2>"$err_tmp" || chown_rc=$?
        if [[ "$chown_rc" -eq "$SCAN_EXIT_ERROR" ]]; then
            _gui_show_error_file "$GUI_TITLE - Hata" "$err_tmp" "Sahiplik değişikliği başarısız oldu."
        else
            generate_permission_action_report "$target_dir" "Sahiplik değişikliği: $owner_spec" "apply" 2>>"$err_tmp" || true
            if [[ -n "${LAST_REPORT_FILE:-}" && -f "$LAST_REPORT_FILE" ]]; then
                _gui_text_file "$GUI_TITLE - Sahiplik Raporu" "$LAST_REPORT_FILE"
            fi
        fi
    else
        _gui_info "$GUI_TITLE - İptal" "İşlem iptal edildi. Dosya sahipliklerinde değişiklik yapılmadı."
    fi

    _remove_temp_file "$err_tmp"
}

# Dizin yapısını ve izinlerini salt-okunur ağaç görünümünde inceler.
_gui_action_tree() {
    local target_dir
    local norm_dir
    local tree_tmp
    local path
    local rel
    local depth_slashes
    local indent
    local perm
    local kind
    local count=0
    local i

    target_dir="$(_gui_select_dir "$GUI_TITLE - Ağaç Yapısı Görüntülenecek Dizini Seçin")" || return 0
    [[ -z "$target_dir" ]] && return 0

    norm_dir="$target_dir"
    while [[ "$norm_dir" != "/" && "$norm_dir" == */ ]]; do
        norm_dir="${norm_dir%/}"
    done

    tree_tmp="$(_create_temp_file)" || return 1
    {
        printf 'Dizin Ağacı (en fazla 3 seviye / 150 öğe)\n'
        printf 'Konum: %s\n' "$norm_dir"
        printf '%s\n\n' "===================================================="

        while IFS= read -r -d '' path; do
            count=$((count + 1))
            if [[ "$count" -gt 150 ]]; then
                printf '\n... (daha fazla öğe var, ilk 150 öğe gösterildi)\n'
                break
            fi

            perm="$(stat -c '%a' -- "$path" 2>/dev/null || printf '???')"
            if [[ "$path" == "$norm_dir" ]]; then
                printf '[d %4s] %s/\n' "$perm" "$(basename -- "$norm_dir")"
                continue
            fi

            if [[ "$norm_dir" == "/" ]]; then
                rel="${path#/}"
            else
                rel="${path#"$norm_dir"/}"
            fi

            depth_slashes="${rel//[^\/]/}"
            indent=""
            for ((i = 0; i <= ${#depth_slashes}; i++)); do
                indent+="  "
            done

            if [[ -L "$path" ]]; then
                kind="l"
                printf '%s[%s %4s] %s -> sembolik bağlantı\n' "$indent" "$kind" "$perm" "$(basename -- "$path")"
            elif [[ -d "$path" ]]; then
                kind="d"
                printf '%s[%s %4s] %s/\n' "$indent" "$kind" "$perm" "$(basename -- "$path")"
            else
                kind="f"
                printf '%s[%s %4s] %s\n' "$indent" "$kind" "$perm" "$(basename -- "$path")"
            fi
        done < <(find "$norm_dir" -maxdepth 3 -print0 2>/dev/null | LC_ALL=C sort -z)
    } > "$tree_tmp"

    _gui_text_file "$GUI_TITLE - Dizin Ağacı" "$tree_tmp"
    _remove_temp_file "$tree_tmp"
}

# Ana GUI döngüsü
gui_run() {
    local choice

    _gui_check_deps || return 1

    while true; do
        choice="$(zenity --list \
            --title="$GUI_TITLE - Grafik Arayüz" \
            --text="İlk kullanımda 'Güvenlik taraması' ile başlayın. Bu işlem dosyalarda değişiklik yapmaz. Fareyle bir satır seçip Tamam'a basın." \
            --width=640 --height=500 \
            --print-column=1 --hide-column=1 \
            --column="Kod" --column="İşlem" --column="Ne yapar?" \
            "scan"     "Güvenlik taraması" "İzin sorunlarını bulur; değişiklik yapmaz" \
            "fix"      "İzin sorunlarını düzelt" "Önce önizleme, sonra onay" \
            "template" "İzin şablonu uygula" "Dosya ve dizin izinlerini düzenler" \
            "chown"    "Sahiplik değiştir" "Önce önizleme, sonra onay" \
            "baseline" "Bütünlük kaydı oluştur" "Dosyaların SHA-256 özetini kaydeder" \
            "verify"   "Bütünlüğü karşılaştır" "Kayıttan sonraki değişiklikleri bulur" \
            "reports"  "Raporları görüntüle" "Önceki tarama ve işlem raporları" \
            "logs"     "İşlem kayıtlarını görüntüle" "Son uygulama olayları" \
            "cron"     "Otomatik taramayı zamanla" "Saatlik, günlük veya haftalık" \
            "tree"     "Dizin ağacını incele" "Klasör yapısı ve izinleri ağaç olarak gösterir" \
            "guide"    "Başlangıç rehberi" "Hangi işlemle başlamalı?" \
            2>/dev/null)" || break

        case "$choice" in
            scan)     _gui_action_scan ;;
            fix)      _gui_action_fix ;;
            template) _gui_action_template ;;
            chown)    _gui_action_chown ;;
            baseline) _gui_action_baseline ;;
            verify)   _gui_action_verify ;;
            reports)  _gui_action_reports ;;
            logs)     _gui_action_logs ;;
            cron)     _gui_action_cron ;;
            tree)     _gui_action_tree ;;
            guide)    _gui_action_guide ;;
            *)        break ;;
        esac
    done

    return 0
}
