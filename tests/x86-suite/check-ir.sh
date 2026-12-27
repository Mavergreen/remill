#!/bin/sh
# platform: host-agnostic
#   usage: REMILL_STAGE=PREFIX sh tests/x86-suite/check-ir.sh record|compare DIRECTORY
#          Record the x86_64 host's IR in DIRECTORY. On another host, require exactly the same IR from
#          its own remill-lift for the same target and instructions, including the return at each end.
set -eu
fail() { echo "FAIL: check-ir: $*" >&2; exit 1; }
[ "$#" -eq 2 ] && [ -d "$2" ] || fail "usage: check-ir.sh record|compare DIRECTORY"
mode=$1 dir=$2
case "$mode" in record|compare) ;; *) fail "unknown mode $mode" ;; esac
lift="${REMILL_STAGE:?name the remill prefix}/bin/remill-lift"
T="$(mktemp -d "${TMPDIR:-/tmp}/remill-ir.XXXXXX")"
trap 'rm -rf "$T"' EXIT

trace() {  # NAME ARCH, hex bytes and their assembly on stdin
  ir="$T/ir-$1.ll" ref="$dir/ir-$1.ll"
  hex="$(awk '{ printf "%s", $1 }')"
  "$lift" --arch "$2" --os macos --address 4096 --bytes "$hex" --ir_out "$ir" > "$T/log" 2>&1 \
    || { cat "$T/log" >&2; fail "cannot lift $1"; }
  grep -q '^define .*@sub_1000(' "$ir" && grep -q 'call .*@__remill_function_return(' "$ir" \
    || fail "$1 did not lift through its return"
  if [ "$mode" = record ]; then
    cp "$ir" "$ref"
  else
    diff -u "$ref" "$ir" > "$T/diff" || { head -60 "$T/diff" >&2; fail "IR differs for $1"; }
  fi
}

trace integer amd64 << 'END'
488b078b0e4801c84811c2 mov rax,[rdi]; mov ecx,[rsi]; add rax,rcx; adc rdx,rax
6629c84819d366f7d3f6d9 sub ax,cx; sbb rbx,rdx; not bx; neg cl
fec066ffca480fafd30fc8 inc al; dec dx; imul rdx,rbx; bswap eax
4821f308e66631d14885d0 and rbx,rsi; or dh,ah; xor cx,dx; test rax,rdx
480f44c30f95c20fb6d80fbece cmovz rax,rbx; setne dl; movzx ebx,al; movsx ecx,dh
4c8d4487104c0fbccb4c0fbdd1f34c0fb8d8 lea r8,[rdi+rax*4+16]; bsf r9,rbx; bsr r10,rcx; popcnt r11,rax
49d3e049c1e90349d1fa49c1cb07 shl r8,cl; shr r9,3; sar r10,1; ror r11,7
c1c0050facc3080fa4d1020fbae301 rol eax,5; shrd ebx,eax,8; shld ecx,edx,2; bt ebx,1
480fabd1660fbaf007410fbaf806c3 bts rcx,rdx; btr ax,7; btc r8d,6; ret
END

trace memory amd64 << 'END'
50515a5b push rax; push rcx; pop rdx; pop rbx
488707f00fc10ef0480fb117410f94c2 xchg [rdi],rax; lock xadd [rsi],ecx; lock cmpxchg [rdi],rdx; sete r10b
f00007f0284f0166f0115702f0195f04 lock add [rdi],al; lock sub [rdi+1],cl; lock adc [rdi+2],dx; lock sbb [rdi+4],ebx
f0482107f048091ef048310f lock and [rdi],rax; lock or [rsi],rbx; lock xor [rdi],rcx
f00fab16f00fb31ff00fbb0ec3 lock bts [rsi],edx; lock btr [rdi],ebx; lock btc [rsi],ecx; ret
END

trace packed amd64 << 'END'
f30f6f07f30f6f0e660f3800c1660ffcc2 movdqu xmm0,[rdi]; movdqu xmm1,[rsi]; pshufb xmm0,xmm1; paddb xmm0,xmm2
660fe0c3660fe3c4660ff5c5660f3804c6 pavgb xmm0,xmm3; pavgw xmm0,xmm4; pmaddwd xmm0,xmm5; pmaddubsw xmm0,xmm6
660f383a07660feec1660fd5c2660fe5c3 pminuw xmm0,[rdi]; pmaxsw xmm0,xmm1; pmullw xmm0,xmm2; pmulhw xmm0,xmm3
660fdcc4660ff9c5660ff6c6660f70c81b paddusb xmm0,xmm4; psubw xmm0,xmm5; psadbw xmm0,xmm6; pshufd xmm1,xmm0,27
660f3a200e05660fc40f05660f3a220e0166480f3a220f01 pinsrb xmm1,[rsi],5; pinsrw xmm1,[rdi],5; pinsrd xmm1,[rsi],1; pinsrq xmm1,[rdi],1
660f76c1660f65c2660f63c3660fd7c0c3 pcmpeqd xmm0,xmm1; pcmpgtw xmm0,xmm2; packsswb xmm0,xmm3; pmovmskb eax,xmm0; ret
END

trace conversions amd64 << 'END'
f2480f2cc0f20f2dd9f3480f2ccaf30f2dd3 cvttsd2si rax,xmm0; cvtsd2si ebx,xmm1; cvttss2si rcx,xmm2; cvtss2si edx,xmm3
660fe6e0f20fe6e9f30f5bf2660f5bfb cvttpd2dq xmm4,xmm0; cvtpd2dq xmm5,xmm1; cvttps2dq xmm6,xmm2; cvtps2dq xmm7,xmm3
f24d0f2ac0f3450f2ac9f3450fe6d2450f5bdb cvtsi2sd xmm8,r8; cvtsi2ss xmm9,r9d; cvtdq2pd xmm10,xmm10; cvtdq2ps xmm11,xmm11
66440f3a0be00066440f3a0be90166440f3a0b370266440f3a0b3e03c3 roundsd xmm12,xmm0,0; roundsd xmm13,xmm1,1; roundsd xmm14,[rdi],2; roundsd xmm15,[rsi],3; ret
END

trace vectors amd64_avx << 'END'
c5f458c2c5ed5ccbc5e459d4 vaddps ymm0,ymm1,ymm2; vsubpd ymm1,ymm2,ymm3; vmulps ymm2,ymm3,ymm4
c5dd581fc5d45e26 vaddpd ymm3,ymm4,[rdi]; vdivps ymm4,ymm5,[rsi]
c5bdfcf7c4c13dfdf9c44135fec2 vpaddb ymm6,ymm7,ymm8; vpaddw ymm7,ymm8,ymm9; vpaddd ymm8,ymm9,ymm10
c4412dfbcbc44125d4d4c4411dfadd vpsubq ymm9,ymm10,ymm11; vpaddq ymm10,ymm11,ymm12; vpsubd ymm11,ymm12,ymm13
c44115efe6c4410ddbefc505ebf0 vpxor ymm12,ymm13,ymm14; vpand ymm13,ymm14,ymm15; vpor ymm14,ymm15,ymm0
c4e2fbf6c3c3 mulx rax,rax,rbx; ret
END
echo "PASS: check-ir ($mode, amd64 and amd64_avx)"
