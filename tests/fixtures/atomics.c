/* A function that runs the R11D-th of atomics.h's instructions, counted from 1, and returns. test-atomics.sh lifts its
   bytes, so nothing else is in this file's code. */
#include "atomics.h"

#define OP(kind, size, text) "dec r11d; jnz 1f; " text "; ret; 1:\n"
__asm__(".intel_syntax noprefix\n.text\n.globl atomics\natomics:\n" WHOLE_OPS REGION_OPS "ud2\n.att_syntax\n");
