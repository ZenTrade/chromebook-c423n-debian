#!/usr/bin/env python3
# 修正 DA7219 PLL 分频基准：板级无独立 MCLK，实际参考是 SSP1 BCLK = 3.072MHz
# 驱动按拓扑声明的 19.2MHz 计算 (INDIV/8, integer=40) -> SRM 永不锁定 -> 无声
# 正确: INDIV_2_TO_4_5(/2), integer=64, frac=0  -> SRM 锁定
import os, ctypes, time, sys

BUS, ADDR = 0, 0x1a
libc = ctypes.CDLL("libc.so.6", use_errno=True)

class i2c_msg(ctypes.Structure):
    _fields_ = [("addr", ctypes.c_uint16), ("flags", ctypes.c_uint16),
                ("len", ctypes.c_uint16), ("buf", ctypes.POINTER(ctypes.c_uint8))]

class rdwr(ctypes.Structure):
    _fields_ = [("msgs", ctypes.POINTER(i2c_msg)), ("nmsgs", ctypes.c_uint32)]

def rd(reg):
    try:
        fd = os.open("/dev/i2c-%d" % BUS, os.O_RDWR)
    except Exception:
        return None
    try:
        rb = (ctypes.c_uint8 * 1)(reg); db = (ctypes.c_uint8 * 1)(0)
        m = (i2c_msg * 2)()
        m[0] = i2c_msg(ADDR, 0, 1, rb)
        m[1] = i2c_msg(ADDR, 1, 1, db)
        o = rdwr(m, 2)
        return db[0] if libc.ioctl(fd, 0x0707, ctypes.byref(o)) >= 0 else None
    except Exception:
        return None
    finally:
        os.close(fd)

def wr(reg, val):
    try:
        fd = os.open("/dev/i2c-%d" % BUS, os.O_RDWR)
    except Exception:
        return False
    try:
        b = (ctypes.c_uint8 * 2)(reg, val)
        m = (i2c_msg * 1)(i2c_msg(ADDR, 0, 2, b))
        o = rdwr(m, 1)
        return libc.ioctl(fd, 0x0707, ctypes.byref(o)) >= 0
    except Exception:
        return False
    finally:
        os.close(fd)

def headset_running():
    try:
        return "RUNNING" in open("/proc/asound/card0/pcm1p/sub0/status").read()
    except Exception:
        return False

def fix_once():
    """返回 (动作, 锁定前0x25, 锁定后0x25)"""
    before = rd(0x25)
    if before is None:
        return ("i2c-err", None, None)
    if before & 0x80:
        return ("already-locked", before, before)
    wr(0x20, 0x80); wr(0x24, 64); wr(0x22, 0x00); wr(0x23, 0x00)
    time.sleep(0.25)
    after = rd(0x25)
    return ("fixed", before, after)

if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "--once":
        act, b, a = fix_once()
        print("%s before=%s after=%s" % (act,
              "0x%02x" % b if b is not None else "??",
              "0x%02x" % a if a is not None else "??"))
        sys.exit(0)

    print("da7219-pll-fix started", flush=True)
    last = None
    while True:
        try:
            if headset_running():
                act, b, a = fix_once()
                key = (act, a)
                if key != last:
                    print("%s before=%s after=%s" % (act,
                          "0x%02x" % b if b is not None else "??",
                          "0x%02x" % a if a is not None else "??"), flush=True)
                    last = key
            else:
                last = None
        except Exception as e:
            print("err:", e, flush=True)
        time.sleep(1)
