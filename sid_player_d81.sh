#!/bin/bash

if [ $# -lt 1 ]; then
    echo "Usage: $0 <sid_folder> [base] [sidplay64.prg]"
    exit 1
fi

SID_FOLDER="$1"
BASE_NAME="${2:-SIDJUKE}"
SIDPLAYER_PRG="$3"
MIN_FREE_BLOCKS=50

[ ! -d "$SID_FOLDER" ] && { echo "Error: '$SID_FOLDER' not found"; exit 1; }

mapfile -t SID_FILES < <(find "$SID_FOLDER" -maxdepth 1 -type f \( -iname '*.sid' \) | sort)
N_FILES=${#SID_FILES[@]}
echo "🎵 Processing $N_FILES .sid files"

DISK_NUM=1
TOTAL_ADDED=0
FILE_IDX=0

c64_name_from() {
    local orig=$(basename "$1")
    # Convert to upper, remove bad chars
    local clean=$(echo "$orig" | tr '[:lower:]' '[:upper:]' | sed 's/[^A-Z0-9._-]//g')
    [[ "$clean" == "" ]] && clean="TUNE.SID"
    
    local base="${clean%.*}"
    local ext="${clean##*.}"
    # If no extension or same as base, default to SID
    [[ "$ext" == "$base" || "$ext" == "" ]] && ext="SID"
    
    # C64 limit: 16 chars total, but we'll stick to 8.3 for safety/readability
    echo "${base:0:8}.${ext:0:3}"
}

free_blocks() {
    c1541 -attach "$1" 8 -dir 2>/dev/null \
      | awk 'tolower($0) ~ /blocks free\./ {print $1}' \
      | head -1
}

get_disk_names() {
    local d81="$1"
    # Attach, get dir, extract quoted strings, strip quotes and SURROUNDING WHITESPACE
    c1541 -attach "$d81" 8 -list 2>/dev/null \
      | grep -o '".*"' | sed 's/"//g' | sed 's/[[:space:]]*$//'
}

generate_unique_name() {
    local proposed="$1"
    local d81_file="$2"
    
    # Get fresh list from disk and store in array
    mapfile -t used_names < <(get_disk_names "$d81_file")
    
    local candidate="$proposed"
    local exists=1
    local counter=1

    while [ $exists -eq 1 ]; do
        exists=0
        for name in "${used_names[@]}"; do
            if [[ "$candidate" == "$name" ]]; then
                exists=1
                break
            fi
        done

        if [ $exists -eq 1 ]; then
            local base="${proposed%.*}"
            local ext="${proposed##*.}"
            # Shorten base to make room for _N (max 16 chars on C64, but keeping 8.3)
            candidate="${base:0:6}_${counter}.${ext:0:3}"
            ((counter++))
        fi
        
        if [ $counter -gt 20 ]; then
            echo "ERR$(date +%s).SID"
            return
        fi
    done
    
    echo "$candidate"
}

silent_c1541() {
    c1541 "$@" 2>/dev/null >/dev/null
}

add_sid_player() {
    local d81_file="$1"
    [ ! -f "$SIDPLAYER_PRG" ] && return 1
    
    local player_name="SIDPLAY64"
    local unique_player=$(generate_unique_name "$player_name" "$d81_file")
    
    echo "  ➕ SID player → $unique_player"
    silent_c1541 -attach "$d81_file" 8 -write "$SIDPLAYER_PRG" "$unique_player"
}

fill_current_disk() {
    local disk_num="$1"
    local d81_file="${BASE_NAME}${disk_num}.d81"
    
    echo "=== 💿 Disk $disk_num: $d81_file ==="
    
    silent_c1541 -format "${BASE_NAME}${disk_num},00" d81 "$d81_file"
    
    if [ -n "$SIDPLAYER_PRG" ]; then
        add_sid_player "$d81_file"
    fi
    
    local disk_added=0
    
    while [[ $FILE_IDX -lt $N_FILES ]]; do
        local sid_file="${SID_FILES[$FILE_IDX]}"
        local proposed=$(c64_name_from "$sid_file")
        
        # Pass disk file to generate_unique_name for real-time check
        local unique_name=$(generate_unique_name "$proposed" "$d81_file")
        
        local free_b=$(free_blocks "$d81_file")
        if [[ -z "$free_b" || "$free_b" -lt $MIN_FREE_BLOCKS ]]; then
            echo "    🛑 Disk full ($free_b blocks left)"
            break
        fi
        
        echo -n "  [$((FILE_IDX+1))/$N_FILES] $(basename "$sid_file") → $unique_name ... "
        silent_c1541 -attach "$d81_file" 8 -write "$sid_file" "$unique_name"
        
        if [[ $? -eq 0 ]]; then
            echo "OK"
        else
            echo "❌"
        fi
        
        ((disk_added++))
        ((TOTAL_ADDED++))
        ((FILE_IDX++))
    done
    
    local free_final=$(free_blocks "$d81_file")
    echo "✅ Disk $disk_num complete: $disk_added SIDs added."
}

# MAIN LOOP
while [[ $FILE_IDX -lt $N_FILES ]]; do
    fill_current_disk "$DISK_NUM"
    ((DISK_NUM++))
done

echo -e "\n🎉 ALL DONE!"
echo "📊 $TOTAL_ADDED SIDs across $((DISK_NUM-1)) disks"
