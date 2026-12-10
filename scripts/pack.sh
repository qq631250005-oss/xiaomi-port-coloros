#!/bin/bash
set -e
cd work
LOG_DIR="packlog"
mkdir -p "$LOG_DIR"
EXEC_LOG="$LOG_DIR/run.log"
exec > >(tee -a "$EXEC_LOG") 2>&1

note() { echo "::notice title=$1::$2"; }
warn() { echo "::warning title=$1::$2"; }
err()  { echo "::error title=$1::$2"; }

dump_logs() {
  local rc=$?
  trap - ERR
  set +e
  err "pack-exit" "pack.sh 退出码 $rc，行号 $LINENO，命令: $BASH_COMMAND"
  local i=0
  while IFS= read -r line; do
    i=$((i + 1))
    if [ "$i" -le 6 ]; then err "log$i" "${line:0:900}"; fi
  done <<< "$(tail -6 "$EXEC_LOG" 2> /dev/null)"
  exit "$rc"
}
trap 'dump_logs' ERR

SUPER_SIZE="${SUPER_SIZE:-9126805504}"
SKIP_PARTS="${SKIP_PARTS:-my_stock}"
DROP_ORDER="my_bigball my_heytap my_carrier my_product"
PART_BYTES=1900000000
OUT=output
mkdir -p "$OUT"
DEVICE="${CFG_DEVICE_MODEL:-${DEVICE_MODEL:-zizhan}}"
SYSTEM_NAME="${CFG_DEVICE_SYSTEM_NAME:-${SYSTEM_NAME:-ColorOS}}"
IMG_BASE="${DEVICE}-${SYSTEM_NAME}-A${ANDROID_VER:-15}-$(date +%y%m%d)"
to_mb() { echo $(( ($(stat -c %s "$1" 2> /dev/null || echo 0) + 1048575) / 1048576 )); }

note "env" "super=$((SUPER_SIZE/1024/1024))MB skip=[$SKIP_PARTS] mode=${PACK_MODE:-super}"
note "dirs" "$(ls -1 coloros 2> /dev/null | tr '\n' ' ' | cut -c1-800)"

EROFS=0; MP=0; TS=0; LZ=0
if command -v mkfs.erofs > /dev/null 2>&1; then
  note "erofs-ver" "$(mkfs.erofs -V 2>&1 | head -1 | cut -c1-200)"
  T=$(mktemp -d)
  mkdir -p "$T/x"
  echo t > "$T/x/f"
  if mkfs.erofs -b 4096 "$T/a.img" "$T/x" > "$T/a.log" 2>&1; then
    EROFS=1
  else
    err "erofs-probe" "$(tail -3 "$T/a.log" | tr '\n' ' ' | cut -c1-800)"
  fi
  if [ "$EROFS" = "1" ]; then
    if mkfs.erofs -b 4096 --mount-point=/x "$T/b.img" "$T/x" > /dev/null 2>&1; then MP=1; fi
    if mkfs.erofs -b 4096 -T 1230768000 "$T/c.img" "$T/x" > /dev/null 2>&1; then TS=1; fi
    if mkfs.erofs -b 4096 -zlz4 "$T/d.img" "$T/x" > /dev/null 2>&1; then LZ=1; fi
  fi
  rm -rf "$T"
else
  err "erofs-missing" "mkfs.erofs 不存在"
fi
note "erofs-cap" "erofs=$EROFS mp=$MP ts=$TS lz4=$LZ"

if [ ! -f /tmp/.ext4ok ]; then
  sudo apt-get install -y android-sdk-ext4-utils > "$LOG_DIR/ext4.log" 2>&1 || true
  touch /tmp/.ext4ok
fi
if command -v make_ext4fs > /dev/null 2>&1; then note "ext4" "make_ext4fs 可用"; else warn "ext4" "make_ext4fs 不可用"; fi

cd coloros
for dir in */; do
  name="${dir%/}"
  case "$name" in merged_my|output|META-INF) continue ;; esac
  case " $SKIP_PARTS " in *" $name "*) continue ;; esac
  if [ ! -d "$name" ]; then continue; fi
  if [ -f "$name.img" ]; then note "pk-$name" "已存在 img，跳过"; continue; fi
  ok=0
  if [ "$EROFS" = "1" ]; then
    A=(-b 4096)
    if [ "$TS" = "1" ]; then A+=(-T 1230768000); fi
    if [ "$MP" = "1" ]; then A+=("--mount-point=/$name"); fi
    if [ "$LZ" = "1" ]; then A+=(-zlz4); fi
    if mkfs.erofs "${A[@]}" "$name.img" "$name" > "../$LOG_DIR/$name.log" 2>&1; then
      ok=1
      note "pk-$name" "erofs ok $(to_mb "$name.img")MB args=${A[*]}"
    else
      err "pk-$name" "erofs 失败: $(tail -2 "../$LOG_DIR/$name.log" | tr '\n' ' ' | cut -c1-700)"
    fi
  fi
  if [ "$ok" = "0" ]; then
    if command -v make_ext4fs > /dev/null 2>&1; then
      SIZE_MB=$(($(du -sk "$name" | cut -f1) / 1024 + 100))
      if make_ext4fs -s -l "${SIZE_MB}M" -a "/$name" "$name.img" "$name" > "../$LOG_DIR/$name.ext4.log" 2>&1; then
        note "pk-$name" "ext4 ok ${SIZE_MB}MB"
      else
        err "pk-$name" "ext4 失败: $(tail -2 "../$LOG_DIR/$name.ext4.log" | tr '\n' ' ' | cut -c1-700)"
        exit 1
      fi
    else
      err "pk-$name" "无可用打包工具"
      exit 1
    fi
  fi
done
cd ..

PARTITIONS=()
TOTAL=0
for img in coloros/*.img; do
  if [ ! -f "$img" ]; then continue; fi
  name=$(basename "$img" .img)
  case "$name" in super|vbmeta*|boot|dtbo|vendor_boot|recovery) continue ;; esac
  case " $SKIP_PARTS " in *" $name "*) continue ;; esac
  PARTITIONS+=("$name")
  TOTAL=$((TOTAL + $(to_mb "$img")))
done
LIMIT=$((SUPER_SIZE/1024/1024))
LIMIT=$((LIMIT - LIMIT/50 - 100))
plan() { local s=""; local p; for p in "${PARTITIONS[@]}"; do s="$s $p:$(to_mb "coloros/$p.img")MB"; done; echo "$s"; }
if [ "$TOTAL" -gt "$LIMIT" ]; then
  for drop in $DROP_ORDER; do
    NEW=()
    for p in "${PARTITIONS[@]}"; do
      if [ "$p" = "$drop" ]; then warn "drop" "跳过 $p"; else NEW+=("$p"); fi
    done
    PARTITIONS=("${NEW[@]}")
    TOTAL=0
    for p in "${PARTITIONS[@]}"; do TOTAL=$((TOTAL + $(to_mb "coloros/$p.img"))); done
    if [ "$TOTAL" -le "$LIMIT" ]; then break; fi
  done
fi
note "plan" "共 $TOTAL MB / 限 $LIMIT MB |$(plan | cut -c1-900)"
if [ "$TOTAL" -gt "$LIMIT" ]; then
  err "plan-over" "$TOTAL > $LIMIT"
  exit 1
fi

LPM=(--device-size="$SUPER_SIZE" --metadata-size=65536 --metadata-slots=3 --block-size=4096 --super-name=super)
LPM+=(--group=qti_dynamic_partitions_a:"$SUPER_SIZE")
LPM+=(--output="$OUT/${IMG_BASE}-super.img")
for p in "${PARTITIONS[@]}"; do
  B=$(stat -c %s "coloros/$p.img")
  SZ=$((B + B/50 + 1048576))
  LPM+=(--partition="$p:readonly:$SZ:qti_dynamic_partitions_a" --image="$p=coloros/$p.img")
done
note "lpmake" "开始，${#PARTITIONS[@]} 个分区"
if lpmake "${LPM[@]}" > "$LOG_DIR/lpmake.log" 2>&1; then
  note "lpmake" "成功"
else
  err "lpmake" "$(tail -3 "$LOG_DIR/lpmake.log" | tr '\n' ' ' | cut -c1-800)"
  exit 1
fi

SUPER_OUT="$OUT/${IMG_BASE}-super.img"
SZ=$(stat -c %s "$SUPER_OUT")
note "super" "$((SZ/1024/1024)) MB"
if [ "$SZ" -gt "$PART_BYTES" ]; then
  split -b 1800M -d -a 2 "$SUPER_OUT" "${OUT}/${IMG_BASE}-super-part"
  rm -f "$SUPER_OUT"
  for f in "${OUT}/${IMG_BASE}-super-part"[0-9][0-9]; do
    if [ -f "$f" ]; then mv "$f" "$f.img"; fi
  done
  note "split" "已分卷 $(ls -1 "$OUT" | grep -c "super-part" || true) 个"
fi
if [ -f "coloros/system.img" ]; then cp "coloros/system.img" "$OUT/${IMG_BASE}-system.img"; fi
note "done" "$(ls -1 "$OUT" | tr '\n' ' ' | cut -c1-800)"
