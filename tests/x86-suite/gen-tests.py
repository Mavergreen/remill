#!/usr/bin/env python3
# platform: host-agnostic
"""usage: gen-tests.py > extra-tests.S

Writes the tests remill's own tests/X86 lacks, in its format: one instruction and its setup each, run natively and
lifted, from every combination of the flags, with all of the state afterwards compared. An instruction with no
semantics is left out, since remill refuses to lift it; add it here when it gains some.

Tests of instructions that write part of a register put different non-zero bits in every part of every operand and of
the old destination, so that a part left alone, copied from the wrong place or zeroed shows.
"""

FLAG_SETS = {'and': 'AF', 'or': 'AF', 'xor': 'AF', 'test': 'AF', 'shl': 'AF', 'shr': 'AF', 'sar': 'AF'}
REG = {8: 'al', 16: 'ax', 32: 'eax', 64: 'rax'}
RCX = {8: 'cl', 16: 'cx', 32: 'ecx', 64: 'rcx'}
MEM = {8: 'BYTE PTR [rsp]', 16: 'WORD PTR [rsp]', 32: 'DWORD PTR [rsp]', 64: 'QWORD PTR [rsp]'}
CONDITIONS = 'z nz b nb be nbe l nl le nle s ns o no p np'.split()

INTS = ['0, 0', '1, 1', '0xffffffffffffffff, 1', '0x7fffffffffffffff, 1', '0x8000000000000000, 0xffffffffffffffff',
        '0x7fff7f7f, 0x80008080', '0x80000000, 0x80000000', '0x123456789abcdef0, 0xfedcba987654321f',
        '0x5a, 0xa5a5a5a5a5a5a5a5']
PACKED_INTS = INTS + ['0x7fff8000ffff0001, 0x80007fff0001ffff', '0x00ff80017f0180ff, 0xff00017f80ff0180',
                      '0x0706050403020100, 0x8f0e0d0c0b0a0908']
# The words whose products' sum wraps, and the bytes whose products' sums saturate, each way.
PRODUCTS = ['0x8000800080008000, 0x8000800080008000', '0xffffffffffffffff, 0x7f7f7f7f7f7f7f7f',
            '0x8080808080808080, 0xffffffffffffffff', '0xff80ff7f80ff7fff, 0x7f80807fff80ff7f']
DOUBLES = [0, 1 << 63, 0x3ff0000000000000, 0xbff8000000000000, 0x4004000000000000, 0x3fe0000000000000,
           0x7ff0000000000000, 0xfff0000000000000, 0x7ff8000000000001, 0x7ff0000000000001, 1, 0x41dfffffffc00000,
           0xc1e0000000200000, 0x43e0000000000000, 0x7fefffffffffffff]
FLOATS = [0, 1 << 31, 0x3f800000, 0xbfc00000, 0x40200000, 0x7f800000, 0xff800000, 0x7fc00001, 0x7f800001, 1,
          0x4f000000, 0x7f7fffff]


def pairs(values):
    return [f'{a:#x}, {values[(i + k) % len(values)]:#x}' for i, a in enumerate(values) for k in (0, 1, 3, 5)]


PACKED_DOUBLES = pairs(DOUBLES)
PACKED_FLOATS = pairs([(high << 32) | low for low, high in zip(FLOATS, FLOATS[3:] + FLOATS[:3])])
# One element to compute with, below distinct bits.
ONE_FLOAT = [f'{0xa1a2a3a400000000 | a:#x}, {0xb1b2b3b400000000 | b:#x}' for a, b in (
    (0x3f800000, 0x40800000), (0x40800000, 0x3f800000), (0x40800000, 0x40800000), (0xbfc00000, 0x3e800000),
    (0x7fc00001, 0x3f800000))]
ONE_DOUBLE = [f'{a:#x}, {b:#x}' for a, b in (
    (0x3ff0000000000000, 0x4010000000000000), (0x4010000000000000, 0x3ff0000000000000),
    (0x4010000000000000, 0x4010000000000000), (0xbff8000000000000, 0x3fd0000000000000),
    (0x7ff8000000000001, 0x3ff0000000000000))]
DISTINCT = ['0xa1a2a3a400000007, 0xb1b2b3b4fffffff9', '0x0102030405060708, 0x1112131415161718']


def around(*integers, digits):
    """The bits of each integer, and of the numbers next to it, in a floating-point format with that many digits."""
    bias, top = {24: (127, 31), 53: (1023, 63)}[digits]
    for n in integers:
        exponent = abs(n).bit_length() - 1
        bits = ((exponent + bias) << (digits - 1)) + (abs(n) << (digits - 1) >> exponent) - (1 << (digits - 1))
        for b in bits - 1, bits, bits + 1:
            yield b | (n < 0) << top


# Halves, NaNs of each sign and kind, infinities, a denormal, and the ends of what 32-bit and 64-bit integers can hold,
# where x86 processors and others convert differently.
TO_INT_DOUBLES = [b for magnitude in (0, 1, 0x3fe0000000000000, 0x3fdfffffffffffff, 0x3fe0000000000001,
                                      0x3ff8000000000000, 0x4004000000000000, 0x7ff0000000000000, 0x7ff0000000000001,
                                      0x7ff8000000000001, 0x7fefffffffffffff) for b in (magnitude, magnitude | 1 << 63)]
TO_INT_DOUBLES += [0x41dfffffffdfffff, 0x41dfffffffe00000, 0x41dfffffffc00000, 0xc1e0000000100000, 0xc1e0000000100001,
                   *around(2**31, -2**31, 2**31 + 1, -2**31 - 1, 2**32 + 5, 2**63, -2**63, digits=53)]
TO_INT_FLOATS = [b for magnitude in (0, 1, 0x3f000000, 0x3effffff, 0x3f000001, 0x3fc00000, 0x40200000, 0x7f800000,
                                     0x7f800001, 0x7fc00001, 0x7f7fffff) for b in (magnitude, magnitude | 1 << 31)]
TO_INT_FLOATS += [*around(2**31, -2**31, 2**32, 2**63, -2**63, digits=24)]
# Pairs, each input in every place.
PACKED_TO_INT_DOUBLES = [f'{a:#x}, {b:#x}' for a, b in zip(TO_INT_DOUBLES, TO_INT_DOUBLES[7:] + TO_INT_DOUBLES[:7])]
PACKED_TO_INT_FLOATS = [f'{b << 32 | a:#x}, {d << 32 | c:#x}' for a, b, c, d in zip(
    *(TO_INT_FLOATS[n:] + TO_INT_FLOATS[:n] for n in (0, 5, 11, 18)))]


def test(name, inputs, body, ignore='', avx=False):
    lines = [f'TEST_BEGIN_64(MG_{name}, 2)']
    if ignore.strip():
        lines.append(f'TEST_IGNORE_FLAGS({ignore})')
    lines += ['TEST_INPUTS(\n    ' + ',\n    '.join(inputs) + ')'] + ['    ' + i for i in body.split(' ; ')]
    lines.append('TEST_END_64')
    if avx:
        lines = ['#if HAS_FEATURE_AVX'] + lines + ['#endif']
    print('\n'.join(lines) + '\n')


def integers():
    push2, both = 'push ARG2_64', 'push ARG2_64 ; mov rax, ARG1_64'
    for size, a in REG.items():
        m = MEM[size]
        for op in 'add sub adc sbb cmp and or xor test'.split():
            undefined = FLAG_SETS.get(op, '')
            if op != 'test':
                test(f'{op}_r_m{size}', INTS, f'{both} ; {op} {a}, {m}', undefined)
            test(f'{op}_m_r{size}', INTS, f'{both} ; {op} {m}, {a}', undefined)
            test(f'{op}_m_i{size}', INTS, f'{push2} ; {op} {m}, 0x5a', undefined)
            if size > 8:
                test(f'{op}_m_I{size}', INTS, f'{push2} ; {op} {m}, 0x7a5a', undefined)
        for op in 'inc dec neg not'.split():
            test(f'{op}_m{size}', INTS, f'{push2} ; {op} {m}')
        for op in 'shl shr sar rol ror rcl rcr'.split():
            undefined = FLAG_SETS.get(op, '')
            test(f'{op}_m{size}_1', INTS, f'{push2} ; {op} {m}, 1', undefined)
            test(f'{op}_m{size}_5', INTS, f'{push2} ; {op} {m}, 5', undefined + ' OF')
            test(f'{op}_m{size}_cl', INTS, f'{push2} ; mov ecx, 3 ; {op} {m}, cl', undefined + ' OF')
        for op in 'mul', 'imul':
            test(f'{op}_m{size}', INTS, f'{both} ; {op} {m}', 'SF ZF AF PF')
        widen = {8: 'cbw', 16: 'cwd', 32: 'cdq', 64: 'cqo'}[size]
        quotients = ['0, 1', '7, 3', '0x7f, 0x7f', '0x64, 0x7', '0x51, 0x101010101010101']
        test(f'div_m{size}', quotients, f'{push2} ; mov eax, ARG1_32 ; xor edx, edx ; div {m}', 'CF OF SF ZF AF PF')
        if size > 8:
            quotients += ['0xffffffffffffff9c, 7', '0xffffffffffffff9c, 0xfffffffffffffff9']
        test(f'idiv_m{size}', quotients, f'{both} ; {widen} ; idiv {m}', 'CF OF SF ZF AF PF')
        test(f'mov_r_m{size}', INTS, f'{both} ; mov {a}, {m}')
        test(f'mov_m_r{size}', INTS, f'{both} ; mov {m}, {a}')
        test(f'mov_m_i{size}', INTS, f'{push2} ; mov {m}, 0x41')
        test(f'xchg_m{size}', INTS, f'{both} ; xchg {m}, {a}')
        test(f'xadd_m{size}', INTS, f'{both} ; lock xadd {m}, {a}')
        test(f'cmpxchg_m{size}', INTS, f'{both} ; mov rcx, 0x1122334455667788 ; lock cmpxchg {m}, {RCX[size]}')
        if size == 8:
            continue
        test(f'imul_r_m{size}', INTS, f'{both} ; imul {a}, {m}', 'SF ZF AF PF')
        test(f'imul_r_m_i{size}', INTS, f'{push2} ; imul {a}, {m}, 0x7b5a', 'SF ZF AF PF')
        for op in 'bsf', 'bsr':
            test(f'{op}_m{size}', INTS[1:], f'{push2} ; {op} {a}, {m}', 'CF OF SF AF PF')
        for cc in CONDITIONS:
            test(f'cmov{cc}_m{size}', INTS[:3], f'{both} ; cmov{cc} {a}, {m}')
        for op in 'shld', 'shrd':
            test(f'{op}_m{size}', INTS, f'{both} ; {op} {m}, {a}, 5', 'OF AF')
        for small in 8, 16:
            if small < size:
                for op in 'movzx', 'movsx':
                    test(f'{op}_r{size}_m{small}', INTS, f'{push2} ; {op} {a}, {MEM[small]}')
    test('movsxd_m', INTS, 'push ARG2_64 ; movsxd rax, DWORD PTR [rsp]')
    for cc in CONDITIONS:
        test(f'set{cc}_m', INTS[:1], f'push ARG2_64 ; set{cc} BYTE PTR [rsp]')
        test(f'cmov{cc}_r', INTS[:3], f'mov rax, ARG1_64 ; cmov{cc} rax, ARG2_64')
        test(f'j{cc}', INTS[:1], f'mov eax, 0 ; j{cc} 77f ; mov eax, 1 ; 77: nop')
    for op in 'clc stc cmc cld std sahf lahf cwde cdqe cdq cqo'.split():
        test(op, INTS, f'mov rax, ARG1_64 ; {op}')
    test('lea', INTS, 'lea rax, [ARG1_64 + 4*ARG2_64 - 0x123]')
    test('lea32', INTS, 'lea eax, [ARG1_64 + 8*ARG2_64 + 0x7123]')
    # Compare succeeds for the first memory value and fails for the second.
    # Nonzero upper halves distinguish a preserved register from a 32-bit write.
    for tag, lock in (('', ''), ('lock_', 'lock ')):
        test(f'{tag}cmpxchg8b', ['0x4444444422222222, 0', '0x8888888877777777, 0'],
             'push ARG1_64 ; mov rax, 0xaaaaaaaa22222222 ; mov rdx, 0xbbbbbbbb44444444 ; '
             f'mov ebx, 5 ; mov ecx, 6 ; {lock}cmpxchg8b [rsp]')
    test('cmpxchg16b', INTS, 'push ARG2_64 ; push ARG1_64 ; lea r8, [rsp - 64] ; and r8, -16 ; mov [r8], ARG1_64 ; '
         'mov [r8 + 8], ARG2_64 ; mov rax, ARG1_64 ; mov rdx, ARG2_64 ; mov rbx, 5 ; mov rcx, 6 ; '
         'lock cmpxchg16b [r8]')
    for op, repeats in (('stos', ('', 'rep ')), ('lods', ('',)), ('movs', ('', 'rep ')),
                        ('scas', ('', 'repne ', 'repe ')), ('cmps', ('', 'repe ', 'repne '))):
        for unit in 'bwdq':
            for repeat in repeats:
                test(f'{repeat.strip()}{op}{unit}', INTS,
                     'push ARG1_64 ; push ARG2_64 ; push ARG1_64 ; push ARG2_64 ; mov rax, ARG1_64 ; '
                     f'lea rsi, [rsp - 128] ; lea rdi, [rsp - 512] ; mov ecx, 5 ; {repeat}{op}{unit}')


def multiplies():
    """MULX with one register for both halves of the product, which keeps the high one."""
    for size, a in (32, 'eax'), (64, 'rax'):
        test(f'mulx_same_r{size}', INTS, f'mov rdx, ARG1_64 ; mov rcx, ARG2_64 ; mulx {a}, {a}, {RCX[size]}')
        test(f'mulx_same_m{size}', INTS, f'push ARG2_64 ; mov rdx, ARG1_64 ; mulx {a}, {a}, {MEM[size]}')


def exchanges():
    """Memory and a register, when the register is also the address or RSP the base, and two registers that overlap."""
    memory = 'push ARG2_64 ; mov rax, rsp'
    for size, a in REG.items():
        m = MEM[size].replace('rsp', 'rax')
        for lock, tag in ('', ''), ('lock ', 'lock_'):
            test(f'{tag}xadd_m{size}_r', INTS, f'push ARG2_64 ; mov rax, ARG1_64 ; {lock}xadd {MEM[size]}, {a}')
            test(f'{tag}xadd_m{size}_base', INTS, f'{memory} ; {lock}xadd {m}, {a}')
            test(f'{tag}cmpxchg_m{size}_base', INTS, f'{memory} ; mov rcx, ARG1_64 ; {lock}cmpxchg {m}, {RCX[size]}')
            test(f'{tag}cmpxchg_m{size}_source_is_base', INTS, f'push ARG2_64 ; mov rax, ARG1_64 ; mov rcx, rsp ; '
                 f'{lock}cmpxchg {MEM[size].replace("rsp", "rcx")}, {RCX[size]}')
        test(f'xchg_m{size}_base', INTS, f'{memory} ; xchg {m}, {a}')
        test(f'xadd_r{size}_r', INTS, f'mov rax, ARG1_64 ; mov rcx, ARG2_64 ; xadd {a}, {RCX[size]}')
        test(f'xadd_r{size}_same', INTS, f'mov rax, ARG1_64 ; xadd {a}, {a}')
    test('xadd_al_ah', INTS + ['0x1234, 0'], 'mov rax, ARG1_64 ; xadd al, ah')
    test('xadd_m8_ah_base', INTS, f'{memory} ; xadd BYTE PTR [rax], ah')


def bit_tests():
    """ZF is unchanged; the processor's manual leaves OF, SF, AF and PF undefined. In memory, a register's bit number is
    signed and reaches other elements, and an immediate one is taken modulo the operand's width."""
    undefined = 'OF SF AF PF'
    bits = [f'0xa5a5a5a5a5a5a5a5, {n:#x}' for n in (0, 9, 15)]
    for op in 'bt bts btr btc'.split():
        for size in 16, 32, 64:
            a, c, m = REG[size], RCX[size], MEM[size]
            test(f'{op}_r_r{size}', bits + ['0xa5a5a5a5a5a5a5a5, 0xffffffffffffffff', '0, 0x47'],
                 f'mov rax, ARG1_64 ; mov rcx, ARG2_64 ; {op} {a}, {c}', undefined)
            test(f'{op}_r_i{size}', bits[:1] + ['0, 0'], f'mov rax, ARG1_64 ; {op} {a}, 9', undefined)
            test(f'{op}_m_r{size}', bits, f'push ARG1_64 ; mov rcx, ARG2_64 ; {op} {m}, {c}', undefined)
            test(f'{op}_m_i{size}', bits[:1] + ['0, 0'], f'push ARG1_64 ; {op} {m}, 9', undefined)

    # Memory with different bits throughout, 256 bytes each way from r8, made without changing a flag.
    memory = ('lea r8, [rsp - 512] ; mov rax, ARG1_64 ; mov ecx, 64 ; 77: lea rax, [rax + 8*rax + 0x12345677] ; '
              'mov [r8 + 8*rcx - 264], rax ; loop 77b')
    numbers = [16, 17, 31, 32, 33, 63, 64, 65, 127, 1000, 2047]
    numbers += [-1] + [-n for n in numbers] + [-2048]
    for op in 'bt bts btr btc'.split():
        for size in 16, 32, 64:
            c, m = RCX[size], MEM[size].replace('rsp', 'r8')
            ns = [n % 2**64 for n in numbers] + ([2**size + 5, 2**size - 7] if size < 64 else [])
            test(f'{op}_far_r{size}', [f'0x123456789abcdef1, {n:#x}' for n in ns],
                 f'{memory} ; mov rcx, ARG2_64 ; {op} {m}, {c}', undefined)
            for n in 16, 17, 31, 32, 33, 47, 63, 64, 65, 127, 128, 200, 255:
                test(f'{op}_far_i{size}_{n}', ['0x123456789abcdef1, 0'], f'{memory} ; {op} {m}, {n}', undefined)
            if op != 'bt':
                test(f'lock_{op}_r{size}', [f'0x123456789abcdef1, {n:#x}' for n in [0, 9] + ns],
                     f'{memory} ; mov rcx, ARG2_64 ; lock {op} {m}, {c}', undefined)
                for n in 9, size, 255:
                    test(f'lock_{op}_i{size}_{n}', ['0x123456789abcdef1, 0'], f'{memory} ; lock {op} {m}, {n}',
                         undefined)


def shifts():
    """By every count, the operand's width and more included. OF is defined only for 1, which tests/X86 has. SHL and SHR
    are left out: for a count of the width or more their CF is undefined."""
    for op in 'rol ror rcl rcr sar'.split():
        undefined = 'OF AF' if op == 'sar' else 'OF'
        for size, a in REG.items():
            # The lowest and highest bits, one of which may end up in CF, differ, each way.
            low, high = {8: (0x35, 0xb4), 16: (0x1235, 0x9234), 32: (0x12345675, 0x92345674),
                         64: (0x123456789abcdef5, 0x923456789abcdef4)}[size]
            counts = list(range(67)) + [127, 128, 192, 255]
            test(f'{op}_r_cl{size}', [f'{v:#x}, {n}' for n in counts for v in (low, high)],
                 f'mov rax, ARG1_64 ; mov rcx, ARG2_64 ; {op} {a}, cl', undefined)
            for n in 0, 1, 7, 8, 9, 16, 17, 18, 24, 27, 31, 32, 33, 40, 63, 64, 65, 255:
                test(f'{op}_r_i{size}_{n}', [f'{low:#x}, 0', f'{high:#x}, 0'],
                     f'mov rax, ARG1_64 ; {op} {a}, {n}', undefined)


# Instructions with semantics in their SSE form alone.
NO_VEX = '''pabsb pabsd pabsw packssdw packsswb pavgb pavgw phsubd phsubw pmaddubsw pmaddwd pmaxsw pmaxub pminsw
            pminub pminuw pmulhrsw pmulhuw pmulhw pmullw pmuludq pshufb pshufhw psignb psignd psignw pslld psllw
            psrad psraw psrld psrlw psubb psubusb psubusw psubw punpckhbw punpckhdq punpckhqdq punpckhwd punpcklbw
            punpckldq punpcklwd shufpd shufps sqrtpd minps maxps minpd maxpd pmaxsb pmaxsd pmaxuw pmaxud pminsb
            pminsd pminud pmulld packusdw pblendw'''.split()

# xmm1 and xmm3 from both arguments, in opposite orders.
LOAD = 'movq xmm1, ARG1_64 ; movq xmm3, ARG2_64 ; punpcklqdq xmm1, xmm3 ; pshufd xmm3, xmm1, 0x4e'
STORE = 'lea r8, [rsp - 80] ; and r8, -32 ; movdqa [r8], xmm3 ; movdqa [r8 + 16], xmm1'
LOAD_YMM = f'{LOAD} ; {STORE} ; vinsertf128 ymm1, ymm1, xmm3, 1 ; vmovdqu ymm3, [r8]'


def vector(op, inputs, memory='XMMWORD', imm=None, unary=False, avx=True, ymm=False):
    """Register and memory forms; xmm2 or ymm2 is the AVX form's destination."""
    avx = avx and op not in NO_VEX
    i, tag = ('', '') if imm is None else (f', {imm}', f'_{imm}')
    x, y = ('', '') if unary else ('xmm1, ', 'ymm1, ')
    test(f'{op}_x_x{tag}', inputs, f'{LOAD} ; {op} xmm1, xmm3{i}')
    if op not in ('pshufhw', 'shufpd'):  # refused with a memory operand
        test(f'{op}_x_m{tag}', inputs, f'{LOAD} ; {STORE} ; {op} xmm1, {memory} PTR [r8]{i}')
    if avx:
        test(f'v{op}_x_x{tag}', inputs, f'{LOAD} ; v{op} xmm2, {x}xmm3{i}', avx=True)
        if op != 'punpcklqdq':  # refused with a memory operand
            test(f'v{op}_x_m{tag}', inputs, f'{LOAD} ; {STORE} ; v{op} xmm2, {x}{memory} PTR [r8]{i}', avx=True)
    if avx and ymm:
        test(f'v{op}_y_y{tag}', inputs, f'{LOAD_YMM} ; v{op} ymm2, {y}ymm3{i}', avx=True)
        test(f'v{op}_y_m{tag}', inputs, f'{LOAD_YMM} ; v{op} ymm2, {y}YMMWORD PTR [r8]{i}', avx=True)


def vectors():
    for op in '''pand pandn por pxor paddb paddw paddd paddq psubb psubw psubd psubq paddsb paddsw paddusb paddusw
                 psubusb psubusw pcmpeqb pcmpeqw pcmpeqd pcmpeqq pcmpgtb pcmpgtw pcmpgtd pcmpgtq pmaddwd pmaddubsw
                 pmuludq pmullw pmulhw pmulhuw pmulhrsw psadbw packsswb packssdw packuswb punpcklbw punpcklwd
                 punpckldq punpcklqdq punpckhbw punpckhwd punpckhdq punpckhqdq pavgb pavgw pminub pminsw pmaxub
                 pmaxsw pminuw pshufb psignb psignw psignd phaddw phaddd phaddsw phsubw phsubd pmaxsb pmaxsd pmaxuw
                 pmaxud pminsb pminsd pminud pmulld packusdw'''.split():
        vector(op, PACKED_INTS)
    counts = ['0x123456789abcdef0, 3', '0x8000800080008000, 15', '0x8000800080008000, 64']
    for op in 'psllw pslld psllq psrlw psrld psrlq psraw psrad'.split():
        vector(op, PACKED_INTS + counts)
    for op in 'psllw pslld psllq psrlw psrld psrlq psraw psrad pslldq psrldq'.split():
        for n in 0, 1, 7, 15, 16, 31, 32, 64, 255:
            test(f'{op}_i{n}', PACKED_INTS, f'{LOAD} ; {op} xmm1, {n}')
            if op not in NO_VEX:
                test(f'v{op}_i{n}', PACKED_INTS, f'{LOAD} ; v{op} xmm2, xmm1, {n}', avx=True)
    for op in 'pabsb pabsw pabsd ptest'.split():
        vector(op, PACKED_INTS, unary=True)
    for n in 0, 0x35, 0xca, 0xff:
        vector('pblendw', PACKED_INTS, imm=n)
    # XMM0, which picks the elements, holds the high half of one operand and the low half of the other.
    for op in 'pblendvb', 'blendvps', 'blendvpd':
        load = f'{LOAD} ; {STORE} ; movdqu xmm0, [r8 + 8]'
        test(f'{op}_x_x', PACKED_INTS, f'{load} ; {op} xmm1, xmm3, xmm0')
        test(f'{op}_x_m', PACKED_INTS, f'{load} ; {op} xmm1, XMMWORD PTR [r8], xmm0')
        test(f'{op}_0_x', PACKED_INTS, f'{load} ; {op} xmm0, xmm3, xmm0')
    for sign in 'sz':
        for sizes, memory in (('bw', 'QWORD'), ('bd', 'DWORD'), ('bq', 'WORD'), ('wd', 'QWORD'), ('wq', 'DWORD'),
                              ('dq', 'QWORD')):
            vector(f'pmov{sign}x{sizes}', PACKED_INTS, memory, unary=True)
    for n in 0, 0x1b, 0x4e, 0xe5:
        for op in 'pshufd', 'pshuflw', 'pshufhw':
            vector(op, PACKED_INTS, imm=n, unary=True)
        vector('shufps', PACKED_FLOATS[:12], imm=n, ymm=True)
        vector('shufpd', PACKED_DOUBLES[:12], imm=n & 3, ymm=True)
    for op in 'andp andnp orp xorp addp subp mulp divp unpcklp unpckhp addsubp haddp'.split():
        ymm = 'unpck' not in op  # refused
        vector(op + 's', PACKED_FLOATS, ymm=ymm)
        vector(op + 'd', PACKED_DOUBLES, ymm=ymm)
    vector('minps', PACKED_FLOATS)
    vector('maxps', PACKED_FLOATS)
    vector('minpd', PACKED_DOUBLES)
    vector('maxpd', PACKED_DOUBLES)
    vector('sqrtpd', PACKED_DOUBLES, unary=True, ymm=True)
    for predicate in range(8):
        vector('cmpps', PACKED_FLOATS, imm=predicate, ymm=True)
        vector('cmppd', PACKED_DOUBLES, imm=predicate, ymm=True)
    for op, inputs, memory in (
            ('comiss', PACKED_FLOATS, 'DWORD'), ('ucomiss', PACKED_FLOATS, 'DWORD'),
            ('comisd', PACKED_DOUBLES, 'QWORD'), ('ucomisd', PACKED_DOUBLES, 'QWORD'),
            ('movshdup', PACKED_FLOATS, 'XMMWORD'), ('movsldup', PACKED_FLOATS, 'XMMWORD'),
            ('movddup', PACKED_DOUBLES, 'QWORD'), ('cvtdq2ps', PACKED_INTS, 'XMMWORD'),
            ('cvtdq2pd', PACKED_INTS, 'QWORD'), ('cvtps2pd', PACKED_FLOATS, 'QWORD')):
        vector(op, inputs, memory, unary=True)
    vector('cvtpd2ps', PACKED_DOUBLES, unary=True, avx=False)
    for op in 'movaps movapd movdqa movups movupd movdqu'.split():
        test(f'{op}_x_m', PACKED_INTS, f'{LOAD} ; {STORE} ; {op} xmm2, [r8]')
    for op in 'movaps movapd movdqa movups movupd movdqu movntdq movntps movntpd'.split():
        test(f'{op}_m_x', PACKED_INTS, f'{LOAD} ; {STORE} ; {op} [r8 + 16], xmm3')
    test('pmovmskb', PACKED_INTS, f'{LOAD} ; pmovmskb eax, xmm1')
    test('movmskps', PACKED_FLOATS, f'{LOAD} ; movmskps eax, xmm1')
    test('movmskpd', PACKED_DOUBLES, f'{LOAD} ; mov rax, ARG2_64 ; movmskpd eax, xmm1')
    # An immediate's higher bits do not count.
    value = 'lea rax, [ARG1_64 + 2*ARG2_64 + 0x5c5d5e5f]'
    for op, r, memory, places in (('pinsrb', 'eax', 'BYTE', (0, 7, 8, 15, 0xfa)),
                                  ('pinsrd', 'eax', 'DWORD', (0, 1, 2, 3, 0xfe)),
                                  ('pinsrq', 'rax', 'QWORD', (0, 1, 0xff))):
        for n in places:
            test(f'{op}_r_{n}', PACKED_INTS, f'{LOAD} ; {value} ; {op} xmm1, {r}, {n}')
            test(f'{op}_m_{n}', PACKED_INTS, f'{LOAD} ; {STORE} ; {op} xmm1, {memory} PTR [r8 + 3], {n}')
    for op, r, memory, n in (('pextrb', 'eax', 'BYTE', 15), ('pextrw', 'eax', 'WORD', 5), ('pextrd', 'eax', 'DWORD', 3),
                             ('pextrq', 'rax', 'QWORD', 1)):
        test(f'{op}_r', PACKED_INTS, f'{LOAD} ; {op} {r}, xmm1, {n}')
        test(f'{op}_m', PACKED_INTS, f'{LOAD} ; push rax ; {op} {memory} PTR [rsp], xmm1, {n}')


def whole_vectors():
    """The instructions whose semantics compute all of the elements together."""
    set_mmx = 'push ARG1_64 ; push ARG2_64 ; movq mm1, [rsp + 8] ; movq mm2, [rsp]'
    for op in 'pshufb pavgb pavgw pmaddwd pmaddubsw'.split():
        test(f'{op}_x_x_products', PRODUCTS, f'{LOAD} ; {op} xmm1, xmm3')
        test(f'{op}_x_m_products', PRODUCTS, f'{LOAD} ; {STORE} ; {op} xmm1, XMMWORD PTR [r8]')
        test(f'{op}_mm_mm', PACKED_INTS + PRODUCTS, f'{set_mmx} ; {op} mm1, mm2')
        test(f'{op}_mm_m', PACKED_INTS + PRODUCTS, f'{set_mmx} ; {op} mm1, QWORD PTR [rsp]')


def to_integers():
    """x86 processors give the integer with only its top bit set for a NaN and for a number out of range."""
    for t in '', 't':
        op = f'cvt{t}ps2dq'
        vector(op, PACKED_TO_INT_FLOATS, unary=True)
        test(f'v{op}_y_y', PACKED_TO_INT_FLOATS, f'{LOAD_YMM} ; v{op} ymm2, ymm1', avx=True)
        test(f'v{op}_y_m', PACKED_TO_INT_FLOATS, f'{LOAD_YMM} ; v{op} ymm2, YMMWORD PTR [r8]', avx=True)
        op = f'cvt{t}pd2dq'
        vector(op, PACKED_TO_INT_DOUBLES, unary=True, avx=False)
        for form, load, operand in (('x_x', LOAD, 'xmm1'), ('x_m', f'{LOAD} ; {STORE}', 'XMMWORD PTR [r8]'),
                                    ('x_y', LOAD_YMM, 'ymm1'), ('x_m256', LOAD_YMM, 'YMMWORD PTR [r8]')):
            test(f'v{op}_{form}', PACKED_TO_INT_DOUBLES, f'{load} ; v{op} xmm2, {operand}', avx=True)
        for p, inputs, memory in ('s', PACKED_TO_INT_FLOATS, 'DWORD'), ('d', PACKED_TO_INT_DOUBLES, 'QWORD'):
            op = f'cvt{t}s{p}2si'
            for size, a in (32, 'eax'), (64, 'rax'):
                for v in '', 'v':
                    test(f'{v}{op}_r{size}', inputs, f'{SET} ; {v}{op} {a}, xmm4', avx=v != '')
                    test(f'{v}{op}_m{size}', inputs, f'{SET} ; {v}{op} {a}, {memory} PTR [rsp]', avx=v != '')

    # The x87's own format, as the number's digits and its sign and exponent; then the two exceptions these can report.
    # No signalling NaN, and no exception from FLD: lifted FLD treats a number in this format as it does the others.
    x87 = []
    for sign in 0, 0x8000:
        for exponent, digits in ((0, 0), (0, 1), (0x3ffe, 1 << 63), (0x3ffe, 2**64 - 1), (0x3fff, 3 << 62),
                                 (0x4000, 5 << 61), (0x7fff, 1 << 63), (0x7fff, 3 << 62 | 1), (0x7ffe, 2**64 - 1),
                                 (0x400e, 1 << 63), (0x401e, 1 << 63), (0x403e, 1 << 63),
                                 (0x400d, 0xfffe << 48), (0x400d, 0xffff << 48), (0x400d, (0xffff << 48) - 1),
                                 (0x400e, 0x80008 << 44), (0x400e, (0x80008 << 44) + 1), (0x400e, 0x8001 << 48),
                                 (0x401d, 2**64 - 2**33), (0x401d, 2**64 - 2**32), (0x401d, 2**64 - 2**32 - 1),
                                 (0x401e, (1 << 63) + (1 << 31)), (0x401e, (1 << 63) + (1 << 31) + 1),
                                 (0x401e, (1 << 63) + (1 << 32)), (0x403d, 2**64 - 1), (0x403d, 2**64 - 2),
                                 (0x403d, 2**64 - 3), (0x403e, (1 << 63) + 1), (0x401f, 5 << 61)):
            x87.append(f'{digits:#x}, {sign | exponent:#x}')
    for op, sizes in ('fist', (16, 32)), ('fistp', (16, 32, 64)), ('fisttp', (16, 32, 64)):
        for size in sizes:
            test(f'{op}{size}', x87, f'push ARG2_64 ; push ARG1_64 ; fld TBYTE PTR [rsp] ; fnclex ; {op} {MEM[size]} ; '
                 'fnstsw ax ; and eax, 0x21', 'AF')


def remainders():
    """FPREM and FPREM1, and the three lowest bits of the quotient, which they leave in C0, C3 and C1. ST0's exponent is
    `apart` more than ST1's. From 64 on the processor takes more than one of either to finish, and says so in C2, so the
    test repeats it as a program must; the bits it then has are the whole quotient's."""
    def normal(n):
        return n << (64 - n.bit_length())

    for apart in 0, 1, 2, 3, 10, 40, 61, 62, 63, 64, 100, 1000:
        pairs = [(1 << 63, 1 << 63), (2**64 - 1, 1 << 63), (1 << 63, 2**64 - 1),
                 (0x9e3779b97f4a7c15, 0xc2b2ae3d27d4eb4f), (0xd1b54a32d192ed03, 0x8ebc6af09c88c6e3),
                 (0xf58476d1ce4e5b97, 0xaaaaaaaaaaaaaaab)]
        # A quotient in the middle of two integers, the lower odd and then even, and the numbers next to it.
        for divisor in 3, 0xfffd:
            for lower in 1, 2, 5, 6:
                a = normal((2 * lower + 1) * divisor)
                pairs += [(a, normal(divisor)), (a - 1, normal(divisor)), (a + 1, normal(divisor))]
        # The number just below a multiple of ST1. Divided, it rounds to the integer above.
        for b in 2**64 - 1, 2**64 - 3, 0xc000000000000001:
            for k in 3, 5, 6, 7:
                multiple = k * b
                pairs.append((multiple >> (multiple.bit_length() - 64), b))
        for signs, sign0, sign1 in ('', 0, 0), ('_minus_plus', 1, 0), ('_plus_minus', 0, 1), ('_minus_minus', 1, 1):
            for op in 'fprem', 'fprem1':
                test(f'{op}_{apart}{signs}', [f'{a:#x}, {b:#x}' for a, b in pairs],
                     f'mov eax, {0x3fff | sign1 << 15:#x} ; push rax ; push ARG2_64 ; fld TBYTE PTR [rsp] ; '
                     f'mov eax, {0x3fff + apart | sign0 << 15:#x} ; push rax ; push ARG1_64 ; fld TBYTE PTR [rsp] ; '
                     f'77: {op} ; fnstsw ax ; test ah, 4 ; jnz 77b ; and eax, 0x4700', 'AF')


def shifts_of_bytes():
    """The sources are concatenated and shifted right by any number of bytes up to 255."""
    set_mmx = 'push ARG1_64 ; push ARG2_64 ; movq mm1, [rsp + 8] ; movq mm2, [rsp]'
    for n in range(256):
        test(f'palignr_x_x_{n}', DISTINCT, f'{LOAD} ; palignr xmm1, xmm3, {n}')
        test(f'palignr_mm_mm_{n}', DISTINCT, f'{set_mmx} ; palignr mm1, mm2, {n}')
    for n in 0, 5, 8, 11, 16, 20, 32, 33, 255:
        test(f'palignr_x_m_{n}', DISTINCT, f'{LOAD} ; {STORE} ; palignr xmm1, XMMWORD PTR [r8], {n}')
        test(f'palignr_mm_m_{n}', DISTINCT, f'{set_mmx} ; palignr mm1, QWORD PTR [rsp], {n}')


# The low halves of xmm4 and xmm5; their high halves, and all of xmm6, keep what tests/X86 starts every test with.
SET = 'push ARG1_64 ; movlpd xmm4, [rsp] ; push ARG2_64 ; movlpd xmm5, [rsp]'


def scalar(op, inputs, memory, imm=None, sse=True, avx=True):
    i, tag = ('', '') if imm is None else (f', {imm}', f'_{imm}')
    m = f'{memory} PTR [rsp]'
    if sse:
        test(f'{op}_r{tag}', inputs, f'{SET} ; {op} xmm4, xmm5{i}')
        test(f'{op}_m{tag}', inputs, f'{SET} ; {op} xmm4, {m}{i}')
        test(f'{op}_same{tag}', inputs, f'{SET} ; {op} xmm4, xmm4{i}')
    if avx:
        for form, operands in (('r', 'xmm6, xmm4, xmm5'), ('m', f'xmm6, xmm4, {m}'), ('dst_is_1', 'xmm4, xmm4, xmm5'),
                               ('dst_is_2', 'xmm5, xmm4, xmm5'), ('dst_is_1_m', f'xmm4, xmm4, {m}')):
            test(f'v{op}_{form}{tag}', inputs, f'{SET} ; v{op} {operands}{i}', avx=True)


def scalars():
    for op in 'add sub mul div min max sqrt'.split():
        scalar(op + 'ss', ONE_FLOAT, 'DWORD')
        scalar(op + 'sd', ONE_DOUBLE, 'QWORD')
    for predicate in range(32):
        scalar('cmpss', ONE_FLOAT, 'DWORD', predicate, sse=predicate < 8)
        scalar('cmpsd', ONE_DOUBLE, 'QWORD', predicate, sse=predicate < 8)
    scalar('cvtss2sd', ONE_FLOAT, 'DWORD')
    scalar('cvtsd2ss', ONE_DOUBLE, 'QWORD')
    for mode in range(5):
        scalar('roundsd', ONE_DOUBLE, 'QWORD', mode, avx=False)
    for p, inputs, memory in (('s', PACKED_FLOATS, 'DWORD'), ('d', PACKED_DOUBLES, 'QWORD')):
        m = f'{memory} PTR [rsp]'
        for size, a in ((32, 'eax'), (64, 'rax')):
            argument = f'ARG1_{size}'
            test(f'cvtsi2s{p}_r{size}', DISTINCT + INTS, f'{SET} ; cvtsi2s{p} xmm4, {argument}')
            test(f'cvtsi2s{p}_m{size}', DISTINCT + INTS, f'{SET} ; cvtsi2s{p} xmm4, {MEM[size]}')
            test(f'vcvtsi2s{p}_r{size}', DISTINCT + INTS, f'{SET} ; vcvtsi2s{p} xmm6, xmm4, {argument}', avx=True)
            test(f'vcvtsi2s{p}_m{size}', DISTINCT + INTS, f'{SET} ; vcvtsi2s{p} xmm6, xmm4, {MEM[size]}', avx=True)
        test(f'movs{p}_r', inputs, f'{SET} ; movs{p} xmm4, xmm5')
        test(f'movs{p}_load', inputs, f'{SET} ; movs{p} xmm4, {m}')
        test(f'movs{p}_store', inputs, f'{SET} ; movs{p} {m}, xmm4')
        test(f'vmovs{p}_r', inputs, f'{SET} ; vmovs{p} xmm6, xmm4, xmm5', avx=True)
        test(f'vmovs{p}_dst_is_2', inputs, f'{SET} ; vmovs{p} xmm5, xmm4, xmm5', avx=True)
        test(f'vmovs{p}_load', inputs, f'{SET} ; vmovs{p} xmm6, {m}', avx=True)
        for half in 'lh':
            op = f'mov{half}p{p}'
            test(f'{op}_load', inputs, f'{SET} ; {op} xmm4, QWORD PTR [rsp]')
            test(f'{op}_store', inputs, f'{SET} ; {op} QWORD PTR [rsp], xmm4')
            test(f'v{op}_load', inputs, f'{SET} ; v{op} xmm6, xmm4, QWORD PTR [rsp]', avx=True)
    for op in 'movhlps', 'movlhps':
        test(f'{op}_r', DISTINCT, f'{SET} ; {op} xmm4, xmm5')
        test(f'v{op}_r', DISTINCT, f'{SET} ; v{op} xmm6, xmm4, xmm5', avx=True)
    test('movq_x_x', DISTINCT, f'{SET} ; movq xmm4, xmm5')
    test('vmovq_x_x', DISTINCT, f'{SET} ; vmovq xmm6, xmm5', avx=True)
    for op, size, element, n in ('movd', 32, 32, None), ('movq', 64, 64, None), ('pinsrw', 32, 16, 5):
        i, first = ('', '') if n is None else (f', {n}', 'xmm4, ')
        for form, source in (('r', f'ARG1_{size}'), ('m', MEM[element])):
            test(f'{op}_{form}', DISTINCT, f'{SET} ; {op} xmm4, {source}{i}')
            test(f'v{op}_{form}', DISTINCT, f'{SET} ; v{op} xmm6, {first}{source}{i}', avx=True)
        if n is None:
            test(f'{op}_r_x', DISTINCT, f'{SET} ; {op} {REG[size]}, xmm4')
            test(f'{op}_m_x', DISTINCT, f'{SET} ; {op} {MEM[size]}, xmm4')


def every_predicate():
    """Comparisons with each immediate from 0 to 255: the SSE forms' predicate is its low 3 bits, the AVX forms' its low
    5. R9 gathers the masks, so that any that is wrong shows. Less, equal, greater and unordered are all among the inputs."""
    floats = ['0x40800000bf800000, 0x3f80000040000000', '0x7fc0000140400000, 0x3f80000040400000',
              '0x7f8000017fc00001, 0x7f8000013f800000', '0xff8000007f800000, 0x7f800000c0000000',
              '0x7fc0000100000000, 0x7fc0000180000000']
    doubles = ['0x3ff0000000000000, 0x4010000000000000', '0x4010000000000000, 0x3ff0000000000000',
               '0x4010000000000000, 0x4010000000000000', '0x7ff8000000000001, 0x3ff0000000000000',
               '0xbff8000000000000, 0x7ff0000000000001', '0x8000000000000000, 0']
    gather = 'pmovmskb eax, xmm2 ; lea r9, [r9 + 8*r9 + 1] ; lea r9, [r9 + rax]'
    high = 'vmovdqu YMMWORD PTR [r8 - 64], ymm2 ; movdqu xmm2, [r8 - 48]'  # VEXTRACTF128 has no semantics
    for op, inputs, memory in (('cmpps', floats, 'XMMWORD'), ('cmppd', doubles, 'XMMWORD'),
                               ('cmpss', floats, 'DWORD'), ('cmpsd', doubles, 'QWORD')):
        m = f'{memory} PTR [r8]'
        for form, source in ('x_x', 'xmm3'), ('x_m', m):
            for v in '', 'v':
                one = f'v{op} xmm2, xmm1, {source}' if v else f'movaps xmm2, xmm1 ; {op} xmm2, {source}'
                test(f'{v}{op}_{form}_every', inputs, f'{LOAD} ; {STORE} ; mov r9d, 0 ; '
                     + ' ; '.join(f'{one}, {n} ; {gather}' for n in range(256)), avx=v != '')
        if memory == 'XMMWORD':
            for form, source in ('y_y', 'ymm3'), ('y_m', 'YMMWORD PTR [r8]'):
                test(f'v{op}_{form}_every', inputs, f'{LOAD_YMM} ; mov r9d, 0 ; ' + ' ; '.join(
                    f'v{op} ymm2, ymm1, {source}, {n} ; {gather} ; {high} ; {gather}' for n in range(256)), avx=True)


if __name__ == '__main__':
    print('/* Written by tests/x86-suite/gen-tests.py. */\n')
    for section in (integers, multiplies, exchanges, bit_tests, shifts, vectors, whole_vectors, to_integers,
                    remainders, shifts_of_bytes, scalars, every_predicate):
        section()
