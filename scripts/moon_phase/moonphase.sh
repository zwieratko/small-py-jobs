#!/bin/sh

# Moon phase calculator
# Usage: ./moonphase.sh [YYYY-MM-DD]

set -eu

DATE="${1:-$(date +%Y-%m-%d)}"

# Convert date to Unix timestamp
case "$(uname -s)" in
    OpenBSD|FreeBSD|Darwin)
        TS=$(date -u -j -f "%Y-%m-%d" "$DATE" "+%s")
        ;;
    Linux)
        TS=$(date -u -d "$DATE" "+%s")
        ;;
    *)
        echo "Unsupported operating system" >&2
        exit 1
        ;;
esac

# Reference new moon: 2000-01-06 18:14 UTC
# Synodic month: 29.530588853 days

awk -v ts="$TS" -v input_date="$DATE" '
BEGIN {
    synodic = 29.530588853
    reference = 947182440

    days = (ts - reference) / 86400
    age = days - synodic * int(days / synodic)

    if (age < 0) age += synodic

    phase = age / synodic
    illumination = (1 - cos(2 * 3.141592653589793 * phase)) / 2 * 100

    if (phase < 0.0625 || phase >= 0.9375)
        name = "Nov (New Moon)"
    else if (phase < 0.1875)
        name = "Dorastajúci kosáčik (Waxing Crescent)"
    else if (phase < 0.3125)
        name = "Prvá štvrť (First Quarter)"
    else if (phase < 0.4375)
        name = "Dorastajúci Mesiac (Waxing Gibbous)"
    else if (phase < 0.5625)
        name = "Spln (Full Moon)"
    else if (phase < 0.6875)
        name = "Cúvajúci Mesiac (Waning Gibbous)"
    else if (phase < 0.8125)
        name = "Posledná štvrť (Last Quarter)"
    else
        name = "Cúvajúci kosáčik (Waning Crescent)"

    printf "Mesiac 🌝 dnes ;)\n"
    printf "Dátum:\t\t%s\n", input_date
    printf "Fáza:\t\t%s\n", name
    printf "Vek (v dňoch):\t%.2f\n", age
    printf "Osvetlenie:\t%.1f%%\n", illumination
}'
