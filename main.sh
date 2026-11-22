#!/bin/bash

# Pardus FileGuard
# Dosya İzinleri ve Bütünlük Denetim Aracı

show_help() {
    echo "======================================"
    echo "           PARDUS FILEGUARD           "
    echo "======================================"
    echo "Kullanim:"
    echo "  ./main.sh --help   Yardim menusu"
    echo "  ./main.sh --cli    Komut satiri modu"
    echo "  ./main.sh --tui    Terminal arayuzu"
    echo "  ./main.sh --gui    Grafik arayuz"
}

case "${1:-}" in
    --help|-h)
        show_help
        ;;
    --cli)
        echo "CLI modu secildi."
        ;;
    --tui)
        echo "TUI modu secildi."
        ;;
    --gui)
        echo "GUI modu secildi."
        ;;
    *)
        echo "Gecersiz veya eksik parametre!"
        show_help
        exit 1
        ;;
esac