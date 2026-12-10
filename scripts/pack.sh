#!/bin/bash
set -e
cd work

PACK_MODE="${PACK_MODE:-zip}"
SUPER_SIZE="${SUPER_SIZE:-8589934592}"
SKIP_PARTS="${SKIP_PARTS:-my_stock}"
DROP_ORDER="my_bigball my_heytap my_carrier my_product"
PART_BYTES=1900000000
OUT=output
mkdir -p "$OUT"
KERNEL_HAS_EROFS="${KERNEL_HAS_EROFS:-true}"
KERNEL_HAS_EROFS_LZ4="${KERNEL_HAS_EROFS_LZ4:-true}"
LOG_DIR="packlog"
mkdir -p "$LOG_DIR"

DEVICE="${CFG_DEVICE_MODEL:-${DEVICE_MODEL:-cannon}}"
SYSTEM_NAME="${CFG_DEVICE_SYSTEM_NAME:-${SYSTEM_NAME:-ColorOS}}"
ANDROID_VER="${ANDROID_VER:-15}"
ANDROID_TAG="A${ANDROID_VER}"
DATE_TAG=$(date +%y%m%d)
IMG_BASE="${DEVICE}-${SYSTEM_NAME}-${ANDROID_TAG}-${DATE_TAG}"

to_mb() { echo $(( ($(stat -c %s "$1") + 1048575) / 1048576 )); }

# ---------- 探测 mkfs.erofs 真正支持哪些参数 ----------
EROFS=0; MP=0; TS=0; LZ=0
if command -v mkfs.erofs > /dev/null 2>&1; then
  echo ">>> mkfs.erofs 版本: $(mkfs.erofs -V 2>&1 | head -1)"
  T=$(mktemp -d)
  mkdir -p "$T/x"
  echo test > "$T/x/f"
  if mkfs.erofs -b 4096 "$T/a.img" "$T/x" > "$T/a.log" 2>&1; then EROFS=1; fi
  if [ "$EROFS" = "1" ]; then
    if mkfs.erofs -b 4096 --mount-point=/x "$T/b.img" "$T/x" > "$T/b.log" 2>&1; then MP=1; fi
    if mkfs.erofs -b 4096 -T 1230768000 "$T/c.img" "$T/x" > "$T/c.log" 2>&1; then TS=1; fi
    if mkfs.erofs -b 4096 -zlz4 "$T/d.img" "$T/x" > "$T/d.log" 2>&1; then LZ=1; fi
  fi
  rm -rf "$T"
fi
echo ">>> erofs 可用=$EROFS  mount-point=$MP  时间戳=$TS  lz4=$LZ"

# ext4 降级工具（Ubuntu 默认不装）
if ! command -v make_ext4fs > /dev/null 2>&1; then
  echo ">>> 安装 android-sdk-ext4-utils"
  sudo apt-get install -y android-sdk-ext4-utils > /dev/null 2>&1 || true
fi

echo ">>> 目标 super 容量: $((SUPER_SIZE/1024/1024)) MB"

pack_partitions() {
  cd coloros
  for dir in */; do
    name="${dir%/}"
    case "$name" in merged_my|output|META-INF) continue ;; esac
    case " $SKIP_PARTS " in *" $name "*) echo ">>> 跳过 $name（配置跳过）"; continue ;; esac
    if [ ! -d "$name" ]; then continue; fi
    if [ -f "$name.img" ]; then continue; fi
    echo ">>> 打包 $name"

    if [ "$EROFS" = "1" ] && [ "$KERNEL_HAS_EROFS" = "true" ]; then
      EROFS_ARGS=(-b 4096)
      if [ "$TS" = "1" ]; then EROFS_ARGS+=(-T 1230768000); fi
      if [ "$MP" = "1" ]; then EROFS_ARGS+=("--mount-point=/$name"); fi
      if [ "$LZ" = "1" ] && [ "$KERNEL_HAS_EROFS_LZ4" = "true" ]; then EROFS_ARGS+=(-zlz4); fi
      if mkfs.erofs "${EROFS_ARGS[@]}" "$name.img" "$name" > "$LOG_DIR/$name.log" 2>&1; then
        echo "    erofs OK: $name.img ($(to_mb "$name.img") MB)"
        continue
      fi
      echo "    erofs 失败，输出如下："
      tail -5 "$LOG_DIR/$name.log" | sed 's/^/      /'
    fi

    if ! command -v make_ext4fs > /dev/null 2>&1; then
      echo "!!! $name: erofs 不可用且 make_ext4fs 不存在，无法打包"
      return 1
    fi
    SIZE_MB=$(($(du -sk "$name" | cut -f1) / 1024 + 100))
    echo "    降级 ext4: $name (${SIZE_MB} MB)"
    make_ext4fs -s -l "${SIZE_MB}M" -a "/$name" "$name.img" "$name"
  done
  cd ..
}

build_zip() {
  cd "$OUT"
  mkdir -p META-INF/com/google/android
  printf '%s\n' 'ui_print("ColorOS Port");' > META-INF/com/google/android/updater-script
  printf '%s\n' '#!/sbin/sh' 'OUTFD=$2' 'ZIPFILE=$3' 'unzip -o "$ZIPFILE" "META-INF/com/google/android/updater-script" -d /tmp' '. /tmp/META-INF/com/google/android/updater-script' > META-INF/com/google/android/update-binary
  chmod +x META-INF/com/google/android/update-binary
  cp ../coloros/*.img . 2> /dev/null || true
  ZIP_NAME="${IMG_BASE}.zip"
  zip -r "$ZIP_NAME" META-INF/ *.img 2> /dev/null || true
  echo ">>> 卡刷包: $OUT/$ZIP_NAME"
  cd ..
}

build_super() {
  PARTITIONS=()
  TOTAL=0
  for img in coloros/*.img; do
    if [ ! -f "$img" ]; then continue; fi
    name=$(basename "$img" .img)
    case "$name" in super|vbmeta|vbmeta_system|boot|dtbo|vendor_boot|recovery) continue ;; esac
    case " $SKIP_PARTS " in *" $name "*) continue ;; esac
    PARTITIONS+=("$name")
    TOTAL=$((TOTAL + $(to_mb "$img")))
  done

  LIMIT=$((SUPER_SIZE/1024/1024))
  LIMIT=$((LIMIT - LIMIT/50 - 100))
  if [ "$TOTAL" -gt "$LIMIT" ]; then
    echo ">>> 总和 $TOTAL MB 超出可用 $LIMIT MB，自动跳过次要分区"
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
    echo "!!! 仍超出：总计 $TOTAL MB > 可用 $LIMIT MB"
    for p in "${PARTITIONS[@]}"; do echo "    $p: $(to_mb "coloros/$p.img") MB"; done
    return 1
  fi

  echo ">>> super 分区计划（共 $TOTAL MB）"
  for p in "${PARTITIONS[@]}"; do echo "    $p: $(to_mb "coloros/$p.img") MB"; done

  LPM_ARGS=(
    --device-size="$SUPER_SIZE"
    --metadata-size=65536
    --metadata-slots=3
    --block-size=4096
    --super-name=super
    --group=qti_dynamic_partitions_a:"$SUPER_SIZE"
    --output="$OUT/${IMG_BASE}-super.img"
  )
  for p in "${PARTITIONS[@]}"; do
    BYTES=$(stat -c %s "coloros/$p.img")
    SZ=$((BYTES + BYTES/50 + 1048576))
    LPM_ARGS+=(--partition="$p:readonly:$SZ:qti_dynamic_partitions_a")
    LPM_ARGS+=(--image="$p=coloros/$p.img")
  done
  lpmake "${LPM_ARGS[@]}"

  SUPER_OUT="$OUT/${IMG_BASE}-super.img"
  SZ=$(stat -c %s "$SUPER_OUT")
  echo ">>> super.img: $((SZ/1024/1024)) MB"

  if [ "$SZ" -gt "$PART_BYTES" ]; then
    split -b 1800M -d -a 2 "$SUPER_OUT" "${OUT}/${IMG_BASE}-super-part"
    rm -f "$SUPER_OUT"
    for f in "${OUT}/${IMG_BASE}-super-part"[0-9][0-9]; do
      if [ -f "$f" ]; then mv "$f" "$f.img"; fi
    done
    echo ">>> 已切分为分卷（刷机前需合并）"
    ls -1 "$OUT" | grep "${IMG_BASE}-super-part"
  fi
}

pack_partitions

if [ -f "coloros/system.img" ]; then
  cp "coloros/system.img" "$OUT/${IMG_BASE}-system.img"
  echo ">>> 系统镜像: $OUT/${IMG_BASE}-system.img"
fi

case "$PACK_MODE" in
  zip) build_zip ;;
  super) build_super ;;
  both)
    build_zip
    build_super
    ;;
esac

echo ">>> 打包完成"
ls -lh "$OUT"
