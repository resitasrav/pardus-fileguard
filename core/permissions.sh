#!/bin/bash

# Pardus FileGuard
# Dosya izinleri analiz modulu

# Herkese yazilabilir dosyalari tespit eder.
scan_world_writable() {

    local target_dir="$1"

    # Dizin kontrolu
    if [[ ! -d "$target_dir" ]]; then
        echo "HATA: Dizin bulunamadi: $target_dir" >&2
        return 1
    fi

    echo "======================================"
    echo "    HERKESE YAZILABILIR DOSYALAR      "
    echo "======================================"
    echo "Taranan dizin: $target_dir"
    echo ""

    find "$target_dir" -type f -perm -0002 -print

}