#!/bin/bash
set -e
cd work
LOG_DIR="packlog"
mkdir -p "$LOG_DIR"
EXEC_LOG="$LOG_DIR/run.log"
exec > >(tee -a "$EXEC_LOG") 2>&1

dump_logs() {
  local rc=$?
  trap - ERR
  set +e
  cd "${GITHUB_WORKSPACE:-..}" 2> /dev/null
  {
    echo "run=$GITHUB_RUN_ID step=pack exit=$rc"
    echo "=== 命令回溯 ==="
    echo "LINENO=$LINENO BASH_COMMAND=$BASH_COMMAND"
    echo "=== 执行日志尾部 ==="
    tail -150 "work/$EXEC_LOG" 2> /dev/null
    for f in work/$LOG_DIR/*.log; do
      if [ -f "$f" ]; then echo "=== $f ==="; tail -40 "$f" 2> /dev/null; fi
    done
    echo "=== output ==="
    ls -lh work/output 2> /dev/null
    echo "=== coloros img ==="
    ls -lh work/coloros/*.img 2> /dev/null | head -40
  } > pack-fail.log 2>&1
  git add pack-fail.log 2> /dev/null
  git -c user.email=actions@github.com -c user.name=actions commit -m "log: pack 失败诊断 $GITHUB_RUN_ID" > /dev/null 2>&1
  git push origin HEAD:main > /dev/null 2>&1
  echo "!!! pack 失败 exit=$rc"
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
ANDROID_TAG="A${ANDROID_VER:-15}"
DATE_TAG=$(date +%y%m%d)
IMG_BASE="${DEVICE}-${SYSTEM_NAME}-${ANDROID_TAG}-${DATE_TAG}"
to_mb() { echo $(( ($(stat -c %s "$1") + 1048575) / 1048576 )); }

EROFS=0; MP=0; TS=0; LZ=0
if command -v mkfs.erofs > /dev/null 2>&1; then
  echo ">>> mkfs.erofs: $(mkfs.erofs -V 2>&1 | head -1 || true)"
  T=$(mktemp -d)
  mkdir -p "$T/x"
  echo t > "$T/x/f"
  if mkfs.erofs -b 4096 "$T/a.img" "$T/x" > "$T/a.log" 2>&1; then
    EROFS=1
  else
    echo ">>> 基础 erofs 测试失败: $(tail -3 "$T/a.log")"
  fi
  if [ "$EROFS" = "1" ]; then
    if mkfs.erofs -b 4096 --mount-point=/x "$T/b.img" "$T/x" > /dev/null 2>&1; then MP=1; fi
    if mkfs.erofs -b 4096 -T 1230768000 "$T/c.img" "$T/x" > /dev/null 2>&1; then TS=1; fi
    if mkfs.erofs -b 4096 -zlz4 "$T/d.img" "$T/x" > /dev/null 2>&1; then LZ=1; fi
  fi
  rm -rf "$T"
fi
echo ">>> erofs=$EROFS mp=$MP ts=$TS lz4=$LZ"
if ! command -v make_ext4fs > /dev/null 2>&1; then
  sudo apt-get install -y android-sdk-ext4-utils > "$LOG_DIR/ext4.log" 2>&1 || true
fi
echo ">>> super=$((SUPER_SIZE/1024/1024))MB skip=[$SKIP_PARTS]"

echo ">>> coloros 目录内容:"
ls -1 coloros | head -60

cd coloros
for dir in */; do
  name="${dir%/}"
  case "$name" in merged_my|output|META-INF) continue ;; esac
  case " $SKIP_PARTS " in *" $name "*) echo ">>> 跳过 $name"; continue ;; esac
  if [ ! -d "$name" ]; then continue; fi
  if [ -f "$name.img" ]; then continue; fi
  echo ">>> 打包 $name"
  ok=0
  if [ "$EROFS" = "1" ]; then
    A=(-b 4096)
    if [ "$TS" = "1" ]; then A+=(-T 1230768000); fi
    if [ "$MP" = "1" ]; then A+=("--mount-point=/$name"); fi
    if [ "$LZ" = "1" ]; then A+=(-zlz4); fi
    echo "    参数: ${A[*]}"
    if mkfs.erofs "${A[@]}" "$name.img" "$name" > "../$LOG_DIR/$name.log" 2>&1; then
      ok=1
    else
      echo "    erofs 失败: $(tail -3 "../$LOG_DIR/$name.log")"
    fi
  fi
  if [ "$ok" = "0" ]; then
    if ! command -v make_ext4fs > /dev/null 2>&1; then
      echo "!!! $name: 无 erofs 且无 make_ext4fs"
      exit 1
    fi
    SIZE_MB=$(($(du -sk "$name" | cut -f1) / 1024 + 100))
    make_ext4fs -s -l "${SIZE_MB}M" -a "/$name" "$name.img" "$name"
  fi
  echo "    完成: $(to_mb "$name.img") MB"
done
cd ..

echo ">>> 统计分区"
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
if [ "$TOTAL" -gt "$LIMIT" ]; then
  echo ">>> $TOTAL MB > $LIMIT MB，自动跳过次要分区"
  for drop in $DROP_ORDER; do
    NEW=()
    for p in "${PARTITIONS[@]}"; do
      if [ "$p" = "$drop" ]; then echo "    跳过 $p"; else NEW+=("$p"); fi
    done
    PARTITIONS=("${NEW[@]}")
    TOTAL=0
    for p in "${PARTITIONS[@]}"; do TOTAL=$((TOTAL + $(to_mb "coloros/$p.img"))); done
    if [ "$TOTAL" -le "$LIMIT" ]; then break; fi
  done
fi
if [ "$TOTAL" -gt "$LIMIT" ]; then
  echo "!!! 仍超出 $TOTAL > $LIMIT"
  for p in "${PARTITIONS[@]}"; do echo "    $p: $(to_mb "coloros/$p.img")MB"; done
  exit 1
fi
echo ">>> 计划共 $TOTAL MB"
for p in "${PARTITIONS[@]}"; do echo "    $p: $(to_mb "coloros/$p.img")MB"; done

LPM=(--device-size="$SUPER_SIZE" --metadata-size=65536 --metadata-slots=3 --block-size=4096 --super-name=super)
LPM+=(--group=qti_dynamic_partitions_a:"$SUPER_SIZE")
LPM+=(--output="$OUT/${IMG_BASE}-super.img")
for p in "${PARTITIONS[@]}"; do
  B=$(stat -c %s "coloros/$p.img")
  SZ=$((B + B/50 + 1048576))
  LPM+=(--partition="$p:readonly:$SZ:qti_dynamic_partitions_a" --image="$p=coloros/$p.img")
done
lpmake "${LPM[@]}"

SUPER_OUT="$OUT/${IMG_BASE}-super.img"
SZ=$(stat -c %s "$SUPER_OUT")
echo ">>> super.img $((SZ/1024/1024)) MB"
if [ "$SZ" -gt "$PART_BYTES" ]; then
  split -b 1800M -d -a 2 "$SUPER_OUT" "${OUT}/${IMG_BASE}-super-part"
  rm -f "$SUPER_OUT"
  for f in "${OUT}/${IMG_BASE}-super-part"[0-9][0-9]; do
    if [ -f "$f" ]; then mv "$f" "$f.img"; fi
  done
  echo ">>> 已切分卷"
  ls -1 "$OUT" | grep "${IMG_BASE}-super-part" || true
fi
if [ -f "coloros/system.img" ]; then
  cp "coloros/system.img" "$OUT/${IMG_BASE}-system.img"
fi
echo ">>> 打包完成"
ls -lh "$OUT"
