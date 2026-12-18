#!/bin/bash
# 按移植圈的分区职责原则组装：
#   vendor / odm / vendor_dlkm 与内核存在 ABI 绑定（vermagic、私有符号、DLKM 依赖），
#   必须与底包 boot 同源，不能整包搬供体的；
#   system / system_ext / product / my_* 属于 framework 层，才可以来自供体 ColorOS。
# 本脚本只做一件事：把硬件侧三个分区换回底包，其余一律不动。
set -e
cd work

note() { echo "::notice title=$1::$2"; }
log()  { echo ">>> $*"; }

HW_PARTS="${HW_PARTS:-vendor odm vendor_dlkm}"
SWITCHED=""
DROPPED=""

for p in $HW_PARTS; do
  if [ -f "base/$p.img" ]; then
    rm -rf "coloros/$p"
    rm -f "coloros/$p.img"
    cp "base/$p.img" "coloros/$p.img"
    MB=$(( $(stat -c %s "base/$p.img") / 1048576 ))
    log "$p <- 底包 ${MB}MB"
    SWITCHED="$SWITCHED $p"
  else
    log "$p 底包缺失，连供体一起剔除（目标机没有该分区）"
    rm -rf "coloros/$p"
    rm -f "coloros/$p.img"
    DROPPED="$DROPPED $p"
  fi
done

# zizhan 的 odm_dlkm 分区大小为 0，供体带来的 odm_dlkm 刷不进去，直接丢掉
if [ ! -f "base/odm_dlkm.img" ]; then
  rm -rf coloros/odm_dlkm
  rm -f coloros/odm_dlkm.img
  log "剔除 odm_dlkm（目标机无此分区）"
  DROPPED="$DROPPED odm_dlkm"
fi

# vbmeta 由刷写侧处理，不随包分发
find coloros/ -maxdepth 1 -name "vbmeta*" -delete 2> /dev/null || true

note "hwbase" "取自底包:[$SWITCHED] 剔除:[$DROPPED]"
note "parts" "$(ls -1 coloros/*.img 2> /dev/null | sed 's|coloros/||' | tr '\n' ' ' | cut -c1-700)"
log "待导出镜像：$(ls -1 coloros/*.img 2> /dev/null | wc -l) 个"
