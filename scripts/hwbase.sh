#!/bin/bash
# 按移植圈的分区职责原则组装：
#   vendor / odm / vendor_dlkm 与内核存在 ABI 绑定（vermagic、私有符号、DLKM 依赖），
#   必须与底包 boot 同源，不能整包搬供体的；
#   system / system_ext / product / my_* 属于 framework 层，才可以来自供体 ColorOS。
# 本轮新增：换回底包 vendor 后把它解成目录再重打，否则小米原版 fstab.qcom 里
#   没有任何 my_* 挂载项，ColorOS 的 /my_product /my_bigball /my_manifest 永远挂不上。
set -e
cd work

note() { echo "::notice title=$1::$2"; }
log()  { echo ">>> $*"; }

HW_PARTS="${HW_PARTS:-vendor odm vendor_dlkm}"
# 需要取底包后重新打包（要往里面写东西）的分区
REPACK_HW_PARTS="${REPACK_HW_PARTS:-vendor}"
SWITCHED=""
DROPPED=""
REPACKED=""

for p in $HW_PARTS; do
  if [ -f "base/$p.img" ]; then
    rm -rf "coloros/$p"
    rm -f "coloros/$p.img"
    cp "base/$p.img" "coloros/$p.img"
    MB=$(( $(stat -c %s "base/$p.img") / 1048576 ))
    log "$p <- 底包 ${MB}MB"
    SWITCHED="$SWITCHED $p"
    case " $REPACK_HW_PARTS " in
      *" $p "*)
        # 解成目录并删掉 img，交给 pack.sh 重打（pack.sh 已改成有目录就必打）
        if sudo fsck.erofs --extract="coloros/$p" "coloros/$p.img" > /dev/null 2>&1; then
          sudo chown -R "$(id -u):$(id -g)" "coloros/$p"
          rm -f "coloros/$p.img"
          log "$p 已解包，将重打（可注入 fstab）"
          REPACKED="$REPACKED $p"
        else
          log "$p 解包失败，保留底包原镜像"
        fi
        ;;
    esac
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

note "hwbase" "取自底包:[$SWITCHED] 剔除:[$DROPPED] 待重打:[$REPACKED]"
note "parts" "$(ls -1 coloros/*.img 2> /dev/null | sed 's|coloros/||' | tr '\n' ' ' | cut -c1-700)"
log "待导出镜像：$(ls -1 coloros/*.img 2> /dev/null | wc -l) 个，待打包目录：$(ls -d coloros/*/ 2> /dev/null | tr '\n' ' ')"
