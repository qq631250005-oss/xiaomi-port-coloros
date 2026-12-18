#!/bin/bash
# 把 ColorOS 依赖的 my_* 挂载项写进底包 vendor 的 fstab.qcom。
# 背景：ColorOS 的 system 里没有自己的 fstab，二阶段用的是小米 /vendor/etc/fstab.qcom，
#       而小米原版 fstab 只列了 system/system_ext/product/vendor/vendor_dlkm/odm/mi_ext，
#       根本没有 my_product / my_bigball / my_manifest 等条目，所以这些分区永远挂不上。
# 本脚本必须在 hwbase.sh 之后、pack.sh 之前跑（此时 coloros/vendor 是底包解开的目录）。
set -e
cd work

note() { echo "::notice title=$1::$2"; }
warn() { echo "::warning title=$1::$2"; }
log()  { echo ">>> $*"; }

MAIN_FSTAB="coloros/vendor/etc/fstab.qcom"
if [ ! -f "$MAIN_FSTAB" ]; then
  warn "fstab-missing" "未找到 $MAIN_FSTAB（vendor 没有被解包重打，本轮 my_* 注入无效）"
  exit 0
fi

# 1) 去掉 AVB / 校验 / 强制加密标记：刷的是非签名 system，留着必然卡 logo
for f in "$MAIN_FSTAB" coloros/vendor/etc/fstab.enableswap; do
  [ -f "$f" ] || continue
  sed -i -E -e 's/,avb_keys=[^ ]*//g' -e 's/,avb=[^ ]*//g' -e 's/,verify[^ ]*//g' -e 's/,forceencrypt=[^ ]*//g' "$f"
done

# 2) 组装 my_* 条目：只有供体真带了该分区才写
BLOCK=""
for p in my_product my_bigball my_manifest my_heytap my_carrier my_region; do
  if [ -d "coloros/$p" ] || [ -f "coloros/$p.img" ]; then
    BLOCK="${BLOCK}${p} /${p} erofs ro wait,slotselect,logical,nofail\n"
    log "挂载项: /$p"
  fi
done

if [ -z "$BLOCK" ]; then
  warn "fstab-empty" "供体里没有任何 my_* 分区，跳过注入"
  exit 0
fi

# 3) 幂等写入（多次跑不会重复追加）
sed -i '/^# PORT_EXTRA_MOUNTS_BEGIN$/,/^# PORT_EXTRA_MOUNTS_END$/d' "$MAIN_FSTAB"
{
  echo "# PORT_EXTRA_MOUNTS_BEGIN"
  printf "$BLOCK"
  echo "# PORT_EXTRA_MOUNTS_END"
} >> "$MAIN_FSTAB"

echo "
===== $MAIN_FSTAB 关键行 ====="
grep -E '^(system|system_ext|product|vendor|my_)|^# PORT' "$MAIN_FSTAB" || true
echo "===== 结束 ====="

note "fstab" "已注入 $(printf "$BLOCK" | grep -c . ) 条 my_* 挂载项"
