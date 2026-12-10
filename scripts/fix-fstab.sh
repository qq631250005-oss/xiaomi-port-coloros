#!/bin/bash
set -e
cd work

# 目标机上必然存在的核心分区：保持第一段挂载行为不变
CORE_PARTS="system|system_ext|product|vendor|vendor_dlkm|odm|metadata|userdata"

find coloros/ -name "fstab*" -type f | while read -r f; do
  sed -i -E -e 's/,avb_keys=[^ ]*//g' -e 's/,avb=[^ ]*//g' -e 's/,verify[^ ]*//g' -e 's/,forceencrypt=[^ ]*//g' "$f"

  # 1) 供体机型独有分区（OPPO 的 my_*/my_stock/odm_dlkm 等）在目标 super 里不存在，
  #    带 first_stage_mount 时会直接挂失败导致卡 logo：降为 nofail 并退出第一段挂载。
  awk -v core="$CORE_PARTS" '
    /^[[:space:]]*#/ { print; next }
    /^[[:space:]]*$/ { print; next }
    {
      line = $0
      src = $1
      if (line ~ /first_stage_mount/ && src !~ ("^(" core ")$")) {
        gsub(/,first_stage_mount/, "", line)
        if (line !~ /nofail/) line = line ",nofail"
      }
      # 2) OPPO 专有物理分区（qmcs / oplusreserve* / vm-bootsys）在小米机上不存在
      if (line ~ /(qmcs|oplusreserve|vm-bootsys)/ && line !~ /nofail/) {
        line = line ",nofail"
      }
      print line
    }
  ' "$f" > "$f.new" && mv "$f.new" "$f"

  echo ">>> fstab 已处理: $f"
  grep -E 'my_|qmcs|oplusreserve|vm-bootsys' "$f" || true
done

find coloros/ -name "vbmeta*" -delete 2>/dev/null || true
echo ">>> fix-fstab 完成"
