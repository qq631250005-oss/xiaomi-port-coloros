#!/bin/bash
set -e
cd work
VERIFY_DIR="verify"
mkdir -p "$VERIFY_DIR"

for img in output/*.img; do
  if [ ! -f "$img" ]; then continue; fi
  name=$(basename "$img")
  if file "$img" | grep -q "EROFS\|ext4"; then
    echo "  ✓ $name"
  else
    echo "  ✗ $name 格式异常" | tee -a "$VERIFY_DIR/errors.log"
  fi
done

# 输出名是 zizhan-ColorOS-A15-YYMMDD-super.img，不能用 [ "$name" = "super" ] 判断
for img in output/*.img; do
  case "$(basename "$img")" in *super*) continue ;; esac
done

if [ -f "output/super.img" ] && command -v lpdump > /dev/null 2>&1; then
  lpdump output/super.img > "$VERIFY_DIR/super_table.txt" 2>&1 || true
fi
MOUNT_BASE="$VERIFY_DIR/mnt"
mkdir -p "$MOUNT_BASE"
for img in output/*.img; do
  if [ ! -f "$img" ]; then continue; fi
  name=$(basename "$img" .img)
  # super 本身不是文件系统，跳过（注意输出名带前后缀，所以用模式匹配）
  case "$name" in *super*) echo "  跳过挂载: $name（super 非文件系统）"; continue ;; esac
  mnt="$MOUNT_BASE/$name"
  mkdir -p "$mnt"
  if sudo mount -o loop,ro "$img" "$mnt" 2> /dev/null; then
    sudo umount "$mnt" 2> /dev/null || true
    echo "  ✓ $name 可挂载"
  else
    echo "  ✗ $name 挂载失败" | tee -a "$VERIFY_DIR/errors.log"
  fi
done
echo ">>> 校验完成"
