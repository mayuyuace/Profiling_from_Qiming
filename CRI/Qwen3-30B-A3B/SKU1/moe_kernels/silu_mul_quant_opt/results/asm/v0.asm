//.kernel _ZN18__sycl_kernel_vllm17quant_kernels_asm31silu_and_mul_mxfp8_quant_kernelIN4sycl3_V13ext6oneapi8bfloat16EN3c1013Float8_e4m3fnELb1ELb0ELb1EfEEvPT0_PT4_PKT_iiNS_14MoEScaleLayoutEfPKiNS_2mx17quant_kernels_asm11ScaleLayoutE
//.platform XE3P_CRI
//.thread_config numGRF=64, numAcc=4, numSWSB=32
//.options_string "-emitCrossThreadOffR0Reloc -hashmovs 433128916 1683828680 -hashmovs1 0 17 "
//.instCount 608
//.RA type	GRAPH_COLORING_FF_RA
//.git-hash bd0ad0a5ffc33574f282d221aa21172f89134223
//.spill flag store 1
//.spill flag load 1
// .inputs
// +----------+----------+--------+----------+------------------+
// | id       | type     |  bytes | at       | from             |
// +----------+----------+--------+----------+------------------+
// | V0044    | :w x 32  |   0x40 | r1       | pti[tid]+0x0     |
// | V0048    | :uq      |    0x8 | r2       | inline+0x0       |
// | V0049    | :uq      |    0x8 | r2+0x8   | inline+0x8       |
// | V0034    | :uq      |    0x8 | r2+0x10  | inline+0x10      |
// | V0474    | :uq      |    0x8 | r2+0x18  | inline+0x18      |
// | V0035    | :uq      |    0x8 | r2+0x20  | inline+0x20      |
// | V0039    | :uq      |    0x8 | r2+0x28  | inline+0x28      |
// | V0036    | :d       |    0x4 | r2+0x30  | inline+0x30      |
// | V0037    | :d       |    0x4 | r2+0x34  | inline+0x34      |
// | V0038    | :f       |    0x4 | r2+0x38  | inline+0x38      |
// | V0475    | :d       |    0x4 | r2+0x3C  | inline+0x3C      |
// | V0050    | :q       |    0x8 | r3       | cti+0x0          |
// | V0051    | :q       |    0x8 | r3+0x8   | cti+0x8          |
// | V0052    | :d       |    0x4 | r3+0x10  | cti+0x10         |
// | V0053    | :d       |    0x4 | r3+0x14  | cti+0x14         |
// | V0043    | :d x 3   |    0xC | r3+0x18  | cti+0x18         |
// +----------+----------+--------+----------+------------------+
// B000: Preds:{},  Succs:{B001}
per_thread_prolog:
(W)     and (1|M0)               acc0.0<1>:ud  r0.4<0;1,0>:uw    0xFF:uw                             //  ALU pipe: int; 
(W)     mov (1|M0)               s0.2<1>:uq    r0.7<0;1,0>:uq                                        //  ALU pipe: int; 
(W)     mad (1|M0)               acc0.0<1>:ud  0x40:uw               acc0.0<0;0>:ud    0x40:uw              //  R_SYM_ADDR_16: __INTEL_PER_THREAD_OFF; ALU pipe: int; 
(W)     mov (16|M0)              r2.0<1>:ud    r1.0<1;1,0>:ud                                        //  ALU pipe: int; 
(W)     add (1|M0)               r63.0<1>:ud   acc0.0<0;1,0>:ud  0x0:ud                              //  R_SYM_ADDR_32: __INTEL_PATCH_CROSS_THREAD_OFFSET_OFF_R0; ALU pipe: int; 
(W)     sendg.ugm (1|M0)         r1       r63:1  null:0  s0.16  0x281680 {A@1,$0} // rd:64 B; load.ugm.d32x16t.a32u.ovf.ca.ca.uc [s0.16+src0] // 
        nop                                                                                          // 
        nop                                                                                          // 
// B001: Preds:{B000},  Succs:{B002}
// cross_thread_prolog:
(W)     mov (1|M0)               s0.3<1>:uq    0x0:uq                                                //  R_SYM_ADDR_32: __INTEL_PATCH_CROSS_THREAD_OFFSET_OFF_R0; ALU pipe: S0; 
(W)     sendg.ugm (1|M0)         r3       r2:1  null:0  s0.24  0x289680 {A@1,$1} // rd:64 B; load.ugm.d32x16t.a64.ovf.ca.ca.uc [s0.24+src0] // 
// B002: Preds:{B001},  Succs:{B003, B039}
// _main_0:
(W)     mov (16|M0)              r36.0<1>:ud   r0.0<1;1,0>:ud                   {Compacted}          //  ALU pipe: int; $1
(W)     or (1|M0)                cr0.0<1>:ud   cr0.0<0;1,0>:ud   0x400004C0:ud              {A@1}    // $1
        sync.nop                             null                             {Compacted,A@1}        // $2
(W)     mov (1|M0)               r2.0<1>:uq    r2.5<0;1,0>:uq                   {Compacted,$1.src}   //  ALU pipe: int; $2
(W)     shl (1|M0)               r2.3<1>:d     r36.1<0;1,0>:d    8:w               {I@3}             //  ALU pipe: int; $7
(W)     sendg.ugm (1|M0)         r2       r2:1  null:0  0x9400 {I@1,$2} // rd:4 B; load.ugm.d32t.a64 [src0] // $3
(W)     sel (1|M0)    (ge)f0.0   r2.0<1>:d     r2.0<0;1,0>:d     0:w               {Compacted,$2.dst} //  ALU pipe: int; $4
(W)     sel (1|M0)    (lt)f0.0   r2.0<1>:d     r2.13<0;1,0>:d    r2.0<0;1,0>:d    {I@1}              //  ALU pipe: int; $5
(W)     mul (1|M0)               r2.10<1>:d    r2.0<0;1,0>:d     r2.12<0;1,0>:d   {I@1}              //  ALU pipe: int; $6
(W)     cmp (32|M0)   (lt)f0.0   null<1>:d     r2.3<0;1,0>:d     r2.10<0;1,0>:d   {I@1}              //  ALU pipe: int; $8
(W&~f0.0) jmpi                               _0_058                                                  // $9
// B003: Preds:{B002},  Succs:{B004}
_0_059:
(W)     cmp (32|M0)   (eq)f0.0   null<1>:f     r2.14<0;1,0>:f    0x7F800000:f               {I@2}    //  ALU pipe: float; $12
(W)     cmp (32|M0)   (gt)f1.0   null<1>:d     r3.4<0;1,0>:d     -1:w               {$1.dst}         //  ALU pipe: int; $16
(W)     asr (1|M0)               r2.7<1>:d     r2.12<0;1,0>:d    31:w                                //  ALU pipe: int; $18
        mov (32|M0)              r60.0<1>:d    r1.0<1;1,0>:uw                   {$0.dst}             //  ALU pipe: int; $11
(W&~f0.0) cmp (32|M0) (ne)f0.0   null<1>:f     r2.14<0;1,0>:f    r2.14<0;1,0>:f                      //  ALU pipe: float; $13
(W)     mov (1|M0)               r2.11<1>:ud   f1.0<0;1,0>:ud                                        //  ALU pipe: int; $16
(W)     cmp (32|M0)   (eq)f1.0   null<1>:d     r2.12<0;1,0>:d    0:w                                 //  ALU pipe: int; $17
(W)     add (1|M0)               r2.0<1>:d     r2.7<0;1,0>:d     r2.12<0;1,0>:d   {I@4}              //  ALU pipe: int; $19
(W)     add (1|M0)               r2.13<1>:d    r3.4<0;1,0>:d     1:w                                 //  ALU pipe: int; $15
(W)     add (1|M0)               r3.5<1>:q     r3.0<0;1,0>:q     -4:w                                //  ALU pipe: int; $21
(W)     mov (1|M0)               r2.2<1>:f     0xB5BFBE8E:f                                          //  ALU pipe: float; $22
(W)     mov (1|M0)               r2.1<1>:f     0xBF317200:f                                          //  ALU pipe: float; $23
(W)     xor (1|M0)               r2.6<1>:d     r2.0<0;1,0>:d     r2.7<0;1,0>:d    {I@3}              //  ALU pipe: int; $20
// B004: Preds:{B038, B003},  Succs:{B005, B006}
_0_060:
        add (32|M0)              r42.0<1>:d    r2.3<0;1,0>:d     r60.0<1;1,0>:d   {Compacted,$5.src} //  ALU pipe: int; $25
(W&~f1.0) jmpi                               _0_061                                                  // $26
// B005: Preds:{B004},  Succs:{B007}
_0_062:
        mov (32|M0)              r40.0<1>:d    -1:w                               {Compacted}        //  ALU pipe: int; $28
(W)     jmpi                                 _0_063                                                  // $29
// B006: Preds:{B004},  Succs:{B007}
_0_061:
(W)     xor (1|M0)               cr0.0<1>:ud   cr0.0<0;1,0>:ud   0x30:uw              {A@1}          // $31
(W)     mov (1|M0)               r2.15<1>:f    r2.6<0;1,0>:ud                   {A@1}                //  ALU pipe: int; $32
        mov (32|M0)              r12.0<1>:f    r42.0<1;1,0>:ud                  {I@6}                //  ALU pipe: int; $35
(W)     mov (1|M0)               r3.9<1>:ud    r2.15<0;1,0>:f                   {I@2}                //  ALU pipe: int; $33
(W)     math.inv (1|M0)          r3.12<1>:f    r2.15<0;1,0>:f                                        //  ALU pipe: math; $36
(W)     add (1|M0)               r3.13<1>:d    r2.6<0;1,0>:d     -r3.9<0;1,0>:d   {I@1}              //  ALU pipe: int; $34
(W)     mov (1|M0)               r3.9<1>:f     0xB4C00000:f                               {I@1}      //  ALU pipe: float; $37
        mov (32|M0)              r8.0<1>:ud    r12.0<1;1,0>:f                   {$4.src}             //  ALU pipe: int; $39
(W)     mad (1|M0)               r2.0<1>:f     r3.12<0;0>:f      r3.9<0;0>:f       r3.12<0>:f       {A@1} //  ALU pipe: float; $37
        add (32|M0)              r4.0<1>:d     r42.0<1;1,0>:d    -r8.0<1;1,0>:d   {Compacted,I@1}    //  ALU pipe: int; $40
        mul (32|M0)              r6.0<1>:f     r12.0<1;1,0>:f    r2.0<0;1,0>:f    {Compacted,F@1}    //  ALU pipe: float; $38
        mov (32|M0)              r10.0<1>:ud   r6.0<1;1,0>:f                    {F@1}                //  ALU pipe: int; $41
(W)     mov (1|M0)               r3.9<1>:f     r3.13<0;1,0>:ud                                       //  ALU pipe: int; $42
        mov (32|M0)              r8.0<1>:f     r4.0<1;1,0>:ud                   {I@3}                //  ALU pipe: int; $43
        mov (32|M0)              r6.0<1>:f     r10.0<1;1,0>:ud                  {I@3}                //  ALU pipe: int; $44
        mad (32|M0)              acc0.0<1>:f   r12.0<1;0>:f      r6.0<1;0>:f       -r2.15<0>:f      {I@1} //  ALU pipe: float; $46 R{} IR{}{E:6,E:3,E:1,},  R{r2,} IR{}{O:6,O:3,},  {BC=1}
        mad (32|M0)              acc2.0<1>:f   r8.0<1;0>:f       r6.0<1;0>:f       -r3.9<0>:f        //  ALU pipe: float; $48
        add (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   acc2.0<1;1,0>:f  {Compacted}        //  ALU pipe: float; $49
        mul (32|M0)              r4.0<1>:f     r2.0<0;1,0>:f     acc0.0<1;1,0>:f  {Compacted}        //  ALU pipe: float; $50
(W)     xor (1|M0)               cr0.0<1>:ud   cr0.0<0;1,0>:ud   0x30:uw              {A@1}          // $51
        mov (32|M0)              r6.0<1>:ud    r4.0<1;1,0>:f                    {A@1}                //  ALU pipe: int; $52
        add (32|M0)              r4.0<1>:d     r6.0<1;1,0>:d     r10.0<1;1,0>:d   {I@1}              //  ALU pipe: int; $53
        mad (32|M0)              r6.0<1>:d     r42.0<1;0>:d      r4.0<1;0>:d       -r2.6<0>:d       {I@1} //  ALU pipe: int; $54 R{} IR{}{E:5,E:2,E:1,},  R{r2,} IR{}{O:5,O:2,},  {BC=1}
        cmp (32|M0)   (ge)f3.0   r8.0<1>:ud    r6.0<1;1,0>:ud    r2.6<0;1,0>:ud   {I@1}              //  ALU pipe: int; $55
        add3 (32|M0)             acc0.0<1>:d   r4.0<1;0>:d       r2.7<0;0>:d       -r8.0<1>:d       {I@1} //  ALU pipe: int; $56
        xor (32|M0)              r40.0<1>:d    acc0.0<1;1,0>:d   r2.7<0;1,0>:d                       //  ALU pipe: int; $57
// B007: Preds:{B006, B005},  Succs:{B025, B008}
_0_063:
        cmp (32|M0)   (lt)f2.0   null<1>:d     r42.0<1;1,0>:d    r2.10<0;1,0>:d                      //  ALU pipe: int; $60
        mad (32|M0)              r44.0<1>:d    r42.0<1;0>:d      r40.0<1;0>:d      -r2.12<0>:d      {I@2} //  ALU pipe: int; $59 R{} IR{}{E:5,E:4,E:1,},  R{r2,} IR{}{O:5,O:4,},  {BC=1}
(~f2.0) mov (32|M0)              r20.0<1>:f    0x0:f                               {$3.src}          //  ALU pipe: float; $63
(~f2.0) goto (32|M0)                         _0_064            _0_066                                // $64
// B008: [inDivergent],  Preds:{B007},  Succs:{B009, B010}
_0_064:
        join (32|M0)                         _0_066                                                  // 
L1024:
        shl (32|M0)              acc0.0<1>:d   r40.0<1;1,0>:d    1:w               {Compacted}       //  ALU pipe: int; $66
        mul (32|M0)              acc0.0<1>:d   acc0.0<1;1,0>:d   r2.12<0;1,0>:d                      //  ALU pipe: int; $67
        add (32|M0)              r6.0<1>:d     acc0.0<1;1,0>:d   r44.0<1;1,0>:d   {I@5}              //  ALU pipe: int; $68
(W)     mov (1|M0)               s0.2<1>:q     r2.4<0;1,0>:q                                         //  ALU pipe: int; $69
        add3 (32|M0)             r4.0<1>:d     acc0.0<1;0>:d     r44.0<1;0>:d      r2.12<0>:d       {Compacted,$4.src} //  ALU pipe: int; $78
        sendg.ugm (32|M0)        r28      r6:2  null:0  s0.16  0x100000005180 {I@2,$6} // rd:512 B; load.ugm.d32x4.a32s [s0.16+0x10*src0] // $69
        sendg.ugm (32|M0)        r20      r4:2  null:0  s0.16  0x100000005180 {A@1,$7} // rd:512 B; load.ugm.d32x4.a32s [s0.16+0x10*src0] // $79
        sync.nop                             null                             {$7.src}               // $71
        mov (32|M0)              r5.0<1>:w     r28.1<2;1,0>:w                   {$6.dst}             //  ALU pipe: int; $71
        mov (32|M0)              r38.0<1>:f    r28.0<2;1,0>:bf                                       //  ALU pipe: int; $88
        mov (32|M0)              r6.0<1>:w     r30.0<2;1,0>:w                                        //  ALU pipe: int; $72
        mov (32|M0)              r7.0<1>:w     r30.1<2;1,0>:w                                        //  ALU pipe: int; $73
        mov (32|M0)              r8.0<1>:w     r32.0<2;1,0>:w                                        //  ALU pipe: int; $74
        mov (32|M0)              r9.0<1>:w     r32.1<2;1,0>:w                                        //  ALU pipe: int; $75
        mov (32|M0)              r10.0<1>:w    r34.0<2;1,0>:w                                        //  ALU pipe: int; $76
        mov (32|M0)              r11.0<1>:w    r34.1<2;1,0>:w                                        //  ALU pipe: int; $77
        mov (32|M0)              r13.0<1>:w    r20.1<2;1,0>:w                   {$7.dst}             //  ALU pipe: int; $81
        mov (32|M0)              r14.0<1>:w    r22.0<2;1,0>:w                                        //  ALU pipe: int; $82
        mov (32|M0)              r15.0<1>:w    r22.1<2;1,0>:w                                        //  ALU pipe: int; $83
        mov (32|M0)              r16.0<1>:w    r24.0<2;1,0>:w                                        //  ALU pipe: int; $84
        mov (32|M0)              r17.0<1>:w    r24.1<2;1,0>:w                                        //  ALU pipe: int; $85
        mov (32|M0)              r18.0<1>:w    r26.0<2;1,0>:w                                        //  ALU pipe: int; $86
        mov (32|M0)              r19.0<1>:w    r26.1<2;1,0>:w                                        //  ALU pipe: int; $87
        mov (32|M0)              r28.0<1>:f    r20.0<2;1,0>:bf                                       //  ALU pipe: int; $89
(W&f0.0) jmpi                                _0_067                                                  // $90
// B009: [inDivergent],  Preds:{B008},  Succs:{B010}
_0_068:
        cmp (32|M0)   (gt)f3.0   null<1>:f     r38.0<1;1,0>:f    r2.14<0;1,0>:f                      //  ALU pipe: float; $92
(f3.0)  mov (32|M0)              r38.0<1>:f    r2.14<0;1,0>:f                                        //  ALU pipe: float; $93
        cmp (32|M0)   (lt)f3.0   null<1>:f     r28.0<1;1,0>:f    -r2.14<0;1,0>:f  {I@2}              //  ALU pipe: float; $94
(f3.0)  sel (32|M0)              acc0.0<1>:f   -r2.14<0;1,0>:f   r28.0<1;1,0>:f                      //  ALU pipe: float; $95
        cmp (32|M0)   (gt)f3.0   null<1>:f     r28.0<1;1,0>:f    r2.14<0;1,0>:f                      //  ALU pipe: float; $96
(f3.0)  sel (32|M0)              r28.0<1>:f    r2.14<0;1,0>:f    acc0.0<1;1,0>:f                     //  ALU pipe: float; $97
// B010: [inDivergent],  Preds:{B009, B008},  Succs:{B011, B012}
_0_067:
        mul (32|M0)              acc0.0<1>:f   r38.0<1;1,0>:f    0xBFB8AA3B:f               {F@5}    //  ALU pipe: float; $99
        rndz (32|M0)             acc0.0<1>:f   acc0.0<1;1,0>:f                                       //  ALU pipe: float; $100
        mad (32|M0)              acc2.0<1>:f   -r38.0<1;0>:f     r2.1<0;0>:f       acc0.0<1>:f       //  ALU pipe: float; $101
        mad (32|M0)              acc2.0<1>:f   acc2.0<1;0>:f     r2.2<0;0>:f       acc0.0<1>:f       //  ALU pipe: float; $102
        mul (32|M0)              acc2.0<1>:f   acc2.0<1;1,0>:f   0x3FB8AA3B:f                        //  ALU pipe: float; $103
        math.exp (32|M0)         acc0.0<1>:f   acc0.0<1;1,0>:f                  {F@2}                //  ALU pipe: math; $104
        cmp (32|M0)   (gt)f3.0   null<1>:f     r38.0<1;1,0>:f    0x42D20000:f                        //  ALU pipe: float; $108
        math.exp (32|M0)         acc2.0<1>:f   acc2.0<1;1,0>:f                                       //  ALU pipe: math; $105
        mul (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   acc2.0<1;1,0>:f  {Compacted}        //  ALU pipe: float; $106
        add (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   0x3F800000:f               {Compacted} //  ALU pipe: float; $107
(~f3.0) sel (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   0x3F800000:f                        //  ALU pipe: float; $109
        cmp (32|M0)   (lt)f3.0   null<1>:f     r38.0<1;1,0>:f    0xC2D20000:f                        //  ALU pipe: float; $110
(~f3.0) sel (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   0x7F800000:f                        //  ALU pipe: float; $111
        math.inv (32|M0)         acc0.0<1>:f   acc0.0<1;1,0>:f                                       //  ALU pipe: math; $113
        mul (32|M0)              acc2.0<1>:f   r38.0<1;1,0>:f    r28.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $112
        mul (32|M0)              r58.0<1>:f    acc2.0<1;1,0>:f   acc0.0<1;1,0>:f  {Compacted}        //  ALU pipe: float; $114
        mov (32|M0)              r26.0<1>:f    r13.0<1;1,0>:bf                                       //  ALU pipe: int; $117
        mov (32|M0)              r24.0<1>:f    r5.0<1;1,0>:bf                                        //  ALU pipe: int; $116
        sel (32|M0)   (ge)f0.0   r34.0<1>:f    (abs)r58.0<1;1,0>:f  0x0:f            {F@1}           //  ALU pipe: float; $115
(W&f0.0) jmpi                                _0_069                                                  // $118
// B011: [inDivergent],  Preds:{B010},  Succs:{B012}
_0_070:
        cmp (32|M0)   (gt)f3.0   null<1>:f     r24.0<1;1,0>:f    r2.14<0;1,0>:f   {I@2}              //  ALU pipe: float; $120
(f3.0)  mov (32|M0)              r24.0<1>:f    r2.14<0;1,0>:f                                        //  ALU pipe: float; $121
        cmp (32|M0)   (lt)f3.0   null<1>:f     r26.0<1;1,0>:f    -r2.14<0;1,0>:f                     //  ALU pipe: float; $122
(f3.0)  sel (32|M0)              acc0.0<1>:f   -r2.14<0;1,0>:f   r26.0<1;1,0>:f                      //  ALU pipe: float; $123
        cmp (32|M0)   (gt)f3.0   null<1>:f     r26.0<1;1,0>:f    r2.14<0;1,0>:f                      //  ALU pipe: float; $124
(f3.0)  sel (32|M0)              r26.0<1>:f    r2.14<0;1,0>:f    acc0.0<1;1,0>:f                     //  ALU pipe: float; $125
// B012: [inDivergent],  Preds:{B011, B010},  Succs:{B013, B014}
_0_069:
        mul (32|M0)              acc0.0<1>:f   r24.0<1;1,0>:f    0xBFB8AA3B:f               {F@5}    //  ALU pipe: float; $127
        rndz (32|M0)             acc0.0<1>:f   acc0.0<1;1,0>:f                                       //  ALU pipe: float; $128
        mad (32|M0)              acc2.0<1>:f   -r24.0<1;0>:f     r2.1<0;0>:f       acc0.0<1>:f       //  ALU pipe: float; $129
        mad (32|M0)              acc2.0<1>:f   acc2.0<1;0>:f     r2.2<0;0>:f       acc0.0<1>:f       //  ALU pipe: float; $130
        mul (32|M0)              acc2.0<1>:f   acc2.0<1;1,0>:f   0x3FB8AA3B:f                        //  ALU pipe: float; $131
        math.exp (32|M0)         acc0.0<1>:f   acc0.0<1;1,0>:f                  {F@2}                //  ALU pipe: math; $132
        cmp (32|M0)   (gt)f3.0   null<1>:f     r24.0<1;1,0>:f    0x42D20000:f                        //  ALU pipe: float; $136
        math.exp (32|M0)         acc2.0<1>:f   acc2.0<1;1,0>:f                                       //  ALU pipe: math; $133
        mul (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   acc2.0<1;1,0>:f  {Compacted}        //  ALU pipe: float; $134
        add (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   0x3F800000:f               {Compacted} //  ALU pipe: float; $135
(~f3.0) sel (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   0x3F800000:f                        //  ALU pipe: float; $137
        cmp (32|M0)   (lt)f3.0   null<1>:f     r24.0<1;1,0>:f    0xC2D20000:f                        //  ALU pipe: float; $138
(~f3.0) sel (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   0x7F800000:f                        //  ALU pipe: float; $139
        math.inv (32|M0)         acc0.0<1>:f   acc0.0<1;1,0>:f                                       //  ALU pipe: math; $141
        mul (32|M0)              acc2.0<1>:f   r24.0<1;1,0>:f    r26.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $140
        mul (32|M0)              r56.0<1>:f    acc2.0<1;1,0>:f   acc0.0<1;1,0>:f  {Compacted}        //  ALU pipe: float; $142
        mov (32|M0)              r24.0<1>:f    r6.0<1;1,0>:bf                   {F@2}                //  ALU pipe: int; $144
        mov (32|M0)              r26.0<1>:f    r14.0<1;1,0>:bf                                       //  ALU pipe: int; $145
        sel (32|M0)   (ge)f0.0   r38.0<1>:f    r34.0<1;1,0>:f    (abs)r56.0<1;1,0>:f {F@1}           //  ALU pipe: float; $143
(W&f0.0) jmpi                                _0_071                                                  // $146
// B013: [inDivergent],  Preds:{B012},  Succs:{B014}
_0_072:
        cmp (32|M0)   (gt)f3.0   null<1>:f     r24.0<1;1,0>:f    r2.14<0;1,0>:f   {I@3}              //  ALU pipe: float; $148
(f3.0)  mov (32|M0)              r24.0<1>:f    r2.14<0;1,0>:f                                        //  ALU pipe: float; $149
        cmp (32|M0)   (lt)f3.0   null<1>:f     r26.0<1;1,0>:f    -r2.14<0;1,0>:f  {I@2}              //  ALU pipe: float; $150
(f3.0)  sel (32|M0)              acc0.0<1>:f   -r2.14<0;1,0>:f   r26.0<1;1,0>:f                      //  ALU pipe: float; $151
        cmp (32|M0)   (gt)f3.0   null<1>:f     r26.0<1;1,0>:f    r2.14<0;1,0>:f                      //  ALU pipe: float; $152
(f3.0)  sel (32|M0)              r26.0<1>:f    r2.14<0;1,0>:f    acc0.0<1;1,0>:f                     //  ALU pipe: float; $153
// B014: [inDivergent],  Preds:{B013, B012},  Succs:{B015, B016}
_0_071:
        mul (32|M0)              acc0.0<1>:f   r24.0<1;1,0>:f    0xBFB8AA3B:f               {F@5}    //  ALU pipe: float; $155
        rndz (32|M0)             acc0.0<1>:f   acc0.0<1;1,0>:f                                       //  ALU pipe: float; $156
        mad (32|M0)              acc2.0<1>:f   -r24.0<1;0>:f     r2.1<0;0>:f       acc0.0<1>:f       //  ALU pipe: float; $157
        mad (32|M0)              acc2.0<1>:f   acc2.0<1;0>:f     r2.2<0;0>:f       acc0.0<1>:f       //  ALU pipe: float; $158
        mul (32|M0)              acc2.0<1>:f   acc2.0<1;1,0>:f   0x3FB8AA3B:f                        //  ALU pipe: float; $159
        math.exp (32|M0)         acc0.0<1>:f   acc0.0<1;1,0>:f                  {F@2}                //  ALU pipe: math; $160
        cmp (32|M0)   (gt)f3.0   null<1>:f     r24.0<1;1,0>:f    0x42D20000:f                        //  ALU pipe: float; $164
        math.exp (32|M0)         acc2.0<1>:f   acc2.0<1;1,0>:f                                       //  ALU pipe: math; $161
        mul (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   acc2.0<1;1,0>:f  {Compacted}        //  ALU pipe: float; $162
        add (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   0x3F800000:f               {Compacted} //  ALU pipe: float; $163
(~f3.0) sel (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   0x3F800000:f                        //  ALU pipe: float; $165
        cmp (32|M0)   (lt)f3.0   null<1>:f     r24.0<1;1,0>:f    0xC2D20000:f                        //  ALU pipe: float; $166
(~f3.0) sel (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   0x7F800000:f                        //  ALU pipe: float; $167
        math.inv (32|M0)         acc0.0<1>:f   acc0.0<1;1,0>:f                                       //  ALU pipe: math; $169
        mul (32|M0)              acc2.0<1>:f   r24.0<1;1,0>:f    r26.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $168
        mul (32|M0)              r54.0<1>:f    acc2.0<1;1,0>:f   acc0.0<1;1,0>:f  {Compacted}        //  ALU pipe: float; $170
        mov (32|M0)              r24.0<1>:f    r7.0<1;1,0>:bf                   {F@2}                //  ALU pipe: int; $172
        mov (32|M0)              r26.0<1>:f    r15.0<1;1,0>:bf                                       //  ALU pipe: int; $173
        sel (32|M0)   (ge)f0.0   r34.0<1>:f    r38.0<1;1,0>:f    (abs)r54.0<1;1,0>:f {F@1}           //  ALU pipe: float; $171 R{} IR{}{E:3,E:3,},  R{} IR{}{O:3,O:11,},  {BC=1}
(W&f0.0) jmpi                                _0_073                                                  // $174
// B015: [inDivergent],  Preds:{B014},  Succs:{B016}
_0_074:
        cmp (32|M0)   (gt)f3.0   null<1>:f     r24.0<1;1,0>:f    r2.14<0;1,0>:f   {I@3}              //  ALU pipe: float; $176
(f3.0)  mov (32|M0)              r24.0<1>:f    r2.14<0;1,0>:f                                        //  ALU pipe: float; $177
        cmp (32|M0)   (lt)f3.0   null<1>:f     r26.0<1;1,0>:f    -r2.14<0;1,0>:f  {I@2}              //  ALU pipe: float; $178
(f3.0)  sel (32|M0)              acc0.0<1>:f   -r2.14<0;1,0>:f   r26.0<1;1,0>:f                      //  ALU pipe: float; $179
        cmp (32|M0)   (gt)f3.0   null<1>:f     r26.0<1;1,0>:f    r2.14<0;1,0>:f                      //  ALU pipe: float; $180
(f3.0)  sel (32|M0)              r26.0<1>:f    r2.14<0;1,0>:f    acc0.0<1;1,0>:f                     //  ALU pipe: float; $181
// B016: [inDivergent],  Preds:{B015, B014},  Succs:{B017, B018}
_0_073:
        mul (32|M0)              acc0.0<1>:f   r24.0<1;1,0>:f    0xBFB8AA3B:f               {F@5}    //  ALU pipe: float; $183
        rndz (32|M0)             acc0.0<1>:f   acc0.0<1;1,0>:f                                       //  ALU pipe: float; $184
        mad (32|M0)              acc2.0<1>:f   -r24.0<1;0>:f     r2.1<0;0>:f       acc0.0<1>:f       //  ALU pipe: float; $185
        mad (32|M0)              acc2.0<1>:f   acc2.0<1;0>:f     r2.2<0;0>:f       acc0.0<1>:f       //  ALU pipe: float; $186
        mul (32|M0)              acc2.0<1>:f   acc2.0<1;1,0>:f   0x3FB8AA3B:f                        //  ALU pipe: float; $187
        math.exp (32|M0)         acc0.0<1>:f   acc0.0<1;1,0>:f                  {F@2}                //  ALU pipe: math; $188
        cmp (32|M0)   (gt)f3.0   null<1>:f     r24.0<1;1,0>:f    0x42D20000:f                        //  ALU pipe: float; $192
        math.exp (32|M0)         acc2.0<1>:f   acc2.0<1;1,0>:f                                       //  ALU pipe: math; $189
        mul (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   acc2.0<1;1,0>:f  {Compacted}        //  ALU pipe: float; $190
        add (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   0x3F800000:f               {Compacted} //  ALU pipe: float; $191
(~f3.0) sel (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   0x3F800000:f                        //  ALU pipe: float; $193
        cmp (32|M0)   (lt)f3.0   null<1>:f     r24.0<1;1,0>:f    0xC2D20000:f                        //  ALU pipe: float; $194
(~f3.0) sel (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   0x7F800000:f                        //  ALU pipe: float; $195
        math.inv (32|M0)         acc0.0<1>:f   acc0.0<1;1,0>:f                                       //  ALU pipe: math; $197
        mul (32|M0)              acc2.0<1>:f   r24.0<1;1,0>:f    r26.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $196
        mul (32|M0)              r52.0<1>:f    acc2.0<1;1,0>:f   acc0.0<1;1,0>:f  {Compacted}        //  ALU pipe: float; $198
        mov (32|M0)              r24.0<1>:f    r8.0<1;1,0>:bf                   {F@2}                //  ALU pipe: int; $200
        mov (32|M0)              r26.0<1>:f    r16.0<1;1,0>:bf                                       //  ALU pipe: int; $201
        sel (32|M0)   (ge)f0.0   r38.0<1>:f    r34.0<1;1,0>:f    (abs)r52.0<1;1,0>:f {F@1}           //  ALU pipe: float; $199
(W&f0.0) jmpi                                _0_075                                                  // $202
// B017: [inDivergent],  Preds:{B016},  Succs:{B018}
_0_076:
        cmp (32|M0)   (gt)f3.0   null<1>:f     r24.0<1;1,0>:f    r2.14<0;1,0>:f   {I@3}              //  ALU pipe: float; $204
(f3.0)  mov (32|M0)              r24.0<1>:f    r2.14<0;1,0>:f                                        //  ALU pipe: float; $205
        cmp (32|M0)   (lt)f3.0   null<1>:f     r26.0<1;1,0>:f    -r2.14<0;1,0>:f  {I@2}              //  ALU pipe: float; $206
(f3.0)  sel (32|M0)              acc0.0<1>:f   -r2.14<0;1,0>:f   r26.0<1;1,0>:f                      //  ALU pipe: float; $207
        cmp (32|M0)   (gt)f3.0   null<1>:f     r26.0<1;1,0>:f    r2.14<0;1,0>:f                      //  ALU pipe: float; $208
(f3.0)  sel (32|M0)              r26.0<1>:f    r2.14<0;1,0>:f    acc0.0<1;1,0>:f                     //  ALU pipe: float; $209
// B018: [inDivergent],  Preds:{B017, B016},  Succs:{B019, B020}
_0_075:
        mul (32|M0)              acc0.0<1>:f   r24.0<1;1,0>:f    0xBFB8AA3B:f               {F@5}    //  ALU pipe: float; $211
        rndz (32|M0)             acc0.0<1>:f   acc0.0<1;1,0>:f                                       //  ALU pipe: float; $212
        mad (32|M0)              acc2.0<1>:f   -r24.0<1;0>:f     r2.1<0;0>:f       acc0.0<1>:f       //  ALU pipe: float; $213
        mad (32|M0)              acc2.0<1>:f   acc2.0<1;0>:f     r2.2<0;0>:f       acc0.0<1>:f       //  ALU pipe: float; $214
        mul (32|M0)              acc2.0<1>:f   acc2.0<1;1,0>:f   0x3FB8AA3B:f                        //  ALU pipe: float; $215
        math.exp (32|M0)         acc0.0<1>:f   acc0.0<1;1,0>:f                  {F@2}                //  ALU pipe: math; $216
        cmp (32|M0)   (gt)f3.0   null<1>:f     r24.0<1;1,0>:f    0x42D20000:f                        //  ALU pipe: float; $220
        math.exp (32|M0)         acc2.0<1>:f   acc2.0<1;1,0>:f                                       //  ALU pipe: math; $217
        mul (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   acc2.0<1;1,0>:f  {Compacted}        //  ALU pipe: float; $218
        add (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   0x3F800000:f               {Compacted} //  ALU pipe: float; $219
(~f3.0) sel (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   0x3F800000:f                        //  ALU pipe: float; $221
        cmp (32|M0)   (lt)f3.0   null<1>:f     r24.0<1;1,0>:f    0xC2D20000:f                        //  ALU pipe: float; $222
(~f3.0) sel (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   0x7F800000:f                        //  ALU pipe: float; $223
        math.inv (32|M0)         acc0.0<1>:f   acc0.0<1;1,0>:f                                       //  ALU pipe: math; $225
        mul (32|M0)              acc2.0<1>:f   r24.0<1;1,0>:f    r26.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $224
        mul (32|M0)              r50.0<1>:f    acc2.0<1;1,0>:f   acc0.0<1;1,0>:f  {Compacted}        //  ALU pipe: float; $226
        mov (32|M0)              r24.0<1>:f    r9.0<1;1,0>:bf                   {F@2}                //  ALU pipe: int; $228
        mov (32|M0)              r26.0<1>:f    r17.0<1;1,0>:bf                                       //  ALU pipe: int; $229
        sel (32|M0)   (ge)f0.0   r34.0<1>:f    r38.0<1;1,0>:f    (abs)r50.0<1;1,0>:f {F@1}           //  ALU pipe: float; $227
(W&f0.0) jmpi                                _0_077                                                  // $230
// B019: [inDivergent],  Preds:{B018},  Succs:{B020}
_0_078:
        cmp (32|M0)   (gt)f3.0   null<1>:f     r24.0<1;1,0>:f    r2.14<0;1,0>:f   {I@3}              //  ALU pipe: float; $232
(f3.0)  mov (32|M0)              r24.0<1>:f    r2.14<0;1,0>:f                                        //  ALU pipe: float; $233
        cmp (32|M0)   (lt)f3.0   null<1>:f     r26.0<1;1,0>:f    -r2.14<0;1,0>:f  {I@2}              //  ALU pipe: float; $234
(f3.0)  sel (32|M0)              acc0.0<1>:f   -r2.14<0;1,0>:f   r26.0<1;1,0>:f                      //  ALU pipe: float; $235
        cmp (32|M0)   (gt)f3.0   null<1>:f     r26.0<1;1,0>:f    r2.14<0;1,0>:f                      //  ALU pipe: float; $236
(f3.0)  sel (32|M0)              r26.0<1>:f    r2.14<0;1,0>:f    acc0.0<1;1,0>:f                     //  ALU pipe: float; $237
// B020: [inDivergent],  Preds:{B019, B018},  Succs:{B021, B022}
_0_077:
        mul (32|M0)              acc0.0<1>:f   r24.0<1;1,0>:f    0xBFB8AA3B:f               {F@5}    //  ALU pipe: float; $239
        rndz (32|M0)             acc0.0<1>:f   acc0.0<1;1,0>:f                                       //  ALU pipe: float; $240
        mad (32|M0)              acc2.0<1>:f   -r24.0<1;0>:f     r2.1<0;0>:f       acc0.0<1>:f       //  ALU pipe: float; $241
        mad (32|M0)              acc2.0<1>:f   acc2.0<1;0>:f     r2.2<0;0>:f       acc0.0<1>:f       //  ALU pipe: float; $242
        mul (32|M0)              acc2.0<1>:f   acc2.0<1;1,0>:f   0x3FB8AA3B:f                        //  ALU pipe: float; $243
        math.exp (32|M0)         acc0.0<1>:f   acc0.0<1;1,0>:f                  {F@2}                //  ALU pipe: math; $244
        cmp (32|M0)   (gt)f3.0   null<1>:f     r24.0<1;1,0>:f    0x42D20000:f                        //  ALU pipe: float; $248
        math.exp (32|M0)         acc2.0<1>:f   acc2.0<1;1,0>:f                                       //  ALU pipe: math; $245
        mul (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   acc2.0<1;1,0>:f  {Compacted}        //  ALU pipe: float; $246
        add (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   0x3F800000:f               {Compacted} //  ALU pipe: float; $247
(~f3.0) sel (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   0x3F800000:f                        //  ALU pipe: float; $249
        cmp (32|M0)   (lt)f3.0   null<1>:f     r24.0<1;1,0>:f    0xC2D20000:f                        //  ALU pipe: float; $250
(~f3.0) sel (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   0x7F800000:f                        //  ALU pipe: float; $251
        math.inv (32|M0)         acc0.0<1>:f   acc0.0<1;1,0>:f                                       //  ALU pipe: math; $253
        mul (32|M0)              acc2.0<1>:f   r24.0<1;1,0>:f    r26.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $252
        mul (32|M0)              r48.0<1>:f    acc2.0<1;1,0>:f   acc0.0<1;1,0>:f  {Compacted}        //  ALU pipe: float; $254
        mov (32|M0)              r24.0<1>:f    r10.0<1;1,0>:bf                  {F@2}                //  ALU pipe: int; $256
        mov (32|M0)              r26.0<1>:f    r18.0<1;1,0>:bf                                       //  ALU pipe: int; $257
        sel (32|M0)   (ge)f0.0   r38.0<1>:f    r34.0<1;1,0>:f    (abs)r48.0<1;1,0>:f {F@1}           //  ALU pipe: float; $255
(W&f0.0) jmpi                                _0_079                                                  // $258
// B021: [inDivergent],  Preds:{B020},  Succs:{B022}
_0_080:
        cmp (32|M0)   (gt)f3.0   null<1>:f     r24.0<1;1,0>:f    r2.14<0;1,0>:f   {I@3}              //  ALU pipe: float; $260
(f3.0)  mov (32|M0)              r24.0<1>:f    r2.14<0;1,0>:f                                        //  ALU pipe: float; $261
        cmp (32|M0)   (lt)f3.0   null<1>:f     r26.0<1;1,0>:f    -r2.14<0;1,0>:f  {I@2}              //  ALU pipe: float; $262
(f3.0)  sel (32|M0)              acc0.0<1>:f   -r2.14<0;1,0>:f   r26.0<1;1,0>:f                      //  ALU pipe: float; $263
        cmp (32|M0)   (gt)f3.0   null<1>:f     r26.0<1;1,0>:f    r2.14<0;1,0>:f                      //  ALU pipe: float; $264
(f3.0)  sel (32|M0)              r26.0<1>:f    r2.14<0;1,0>:f    acc0.0<1;1,0>:f                     //  ALU pipe: float; $265
// B022: [inDivergent],  Preds:{B021, B020},  Succs:{B023, B024}
_0_079:
        mul (32|M0)              acc0.0<1>:f   r24.0<1;1,0>:f    0xBFB8AA3B:f               {F@5}    //  ALU pipe: float; $267
        rndz (32|M0)             acc0.0<1>:f   acc0.0<1;1,0>:f                                       //  ALU pipe: float; $268
        mad (32|M0)              acc2.0<1>:f   -r24.0<1;0>:f     r2.1<0;0>:f       acc0.0<1>:f       //  ALU pipe: float; $269
        mad (32|M0)              acc2.0<1>:f   acc2.0<1;0>:f     r2.2<0;0>:f       acc0.0<1>:f       //  ALU pipe: float; $270
        mul (32|M0)              acc2.0<1>:f   acc2.0<1;1,0>:f   0x3FB8AA3B:f                        //  ALU pipe: float; $271
        math.exp (32|M0)         acc0.0<1>:f   acc0.0<1;1,0>:f                  {F@2}                //  ALU pipe: math; $272
        cmp (32|M0)   (gt)f3.0   null<1>:f     r24.0<1;1,0>:f    0x42D20000:f                        //  ALU pipe: float; $276
        math.exp (32|M0)         acc2.0<1>:f   acc2.0<1;1,0>:f                                       //  ALU pipe: math; $273
        mul (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   acc2.0<1;1,0>:f  {Compacted}        //  ALU pipe: float; $274
        add (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   0x3F800000:f               {Compacted} //  ALU pipe: float; $275
(~f3.0) sel (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   0x3F800000:f                        //  ALU pipe: float; $277
        cmp (32|M0)   (lt)f3.0   null<1>:f     r24.0<1;1,0>:f    0xC2D20000:f                        //  ALU pipe: float; $278
(~f3.0) sel (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   0x7F800000:f                        //  ALU pipe: float; $279
        math.inv (32|M0)         acc0.0<1>:f   acc0.0<1;1,0>:f                                       //  ALU pipe: math; $281
        mul (32|M0)              acc2.0<1>:f   r24.0<1;1,0>:f    r26.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $280
        mul (32|M0)              r46.0<1>:f    acc2.0<1;1,0>:f   acc0.0<1;1,0>:f  {Compacted}        //  ALU pipe: float; $282
        mov (32|M0)              r4.0<1>:f     r19.0<1;1,0>:bf                                       //  ALU pipe: int; $285
        sel (32|M0)   (ge)f0.0   r22.0<1>:f    r38.0<1;1,0>:f    (abs)r46.0<1;1,0>:f {F@1}           //  ALU pipe: float; $283
        mov (32|M0)              r20.0<1>:f    r11.0<1;1,0>:bf                                       //  ALU pipe: int; $284
(W&f0.0) jmpi                                _0_081                                                  // $286
// B023: [inDivergent],  Preds:{B022},  Succs:{B024}
_0_082:
        cmp (32|M0)   (gt)f3.0   null<1>:f     r20.0<1;1,0>:f    r2.14<0;1,0>:f   {I@2}              //  ALU pipe: float; $288
(f3.0)  mov (32|M0)              r20.0<1>:f    r2.14<0;1,0>:f                                        //  ALU pipe: float; $289
        cmp (32|M0)   (lt)f3.0   null<1>:f     r4.0<1;1,0>:f     -r2.14<0;1,0>:f                     //  ALU pipe: float; $290
(f3.0)  sel (32|M0)              acc0.0<1>:f   -r2.14<0;1,0>:f   r4.0<1;1,0>:f                       //  ALU pipe: float; $291
        cmp (32|M0)   (gt)f3.0   null<1>:f     r4.0<1;1,0>:f     r2.14<0;1,0>:f                      //  ALU pipe: float; $292
(f3.0)  sel (32|M0)              r4.0<1>:f     r2.14<0;1,0>:f    acc0.0<1;1,0>:f                     //  ALU pipe: float; $293
// B024: [inDivergent],  Preds:{B023, B022},  Succs:{B025}
_0_081:
        mul (32|M0)              acc0.0<1>:f   r20.0<1;1,0>:f    0xBFB8AA3B:f               {F@5}    //  ALU pipe: float; $295
        rndz (32|M0)             acc0.0<1>:f   acc0.0<1;1,0>:f                                       //  ALU pipe: float; $296
        mad (32|M0)              acc2.0<1>:f   -r20.0<1;0>:f     r2.1<0;0>:f       acc0.0<1>:f       //  ALU pipe: float; $297
        mad (32|M0)              acc2.0<1>:f   acc2.0<1;0>:f     r2.2<0;0>:f       acc0.0<1>:f       //  ALU pipe: float; $298
        mul (32|M0)              acc2.0<1>:f   acc2.0<1;1,0>:f   0x3FB8AA3B:f                        //  ALU pipe: float; $299
        math.exp (32|M0)         acc0.0<1>:f   acc0.0<1;1,0>:f                  {F@2}                //  ALU pipe: math; $300
        cmp (32|M0)   (gt)f3.0   null<1>:f     r20.0<1;1,0>:f    0x42D20000:f                        //  ALU pipe: float; $304
        math.exp (32|M0)         acc2.0<1>:f   acc2.0<1;1,0>:f                                       //  ALU pipe: math; $301
        mul (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   acc2.0<1;1,0>:f  {Compacted}        //  ALU pipe: float; $302
        add (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   0x3F800000:f               {Compacted} //  ALU pipe: float; $303
(~f3.0) sel (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   0x3F800000:f                        //  ALU pipe: float; $305
        cmp (32|M0)   (lt)f3.0   null<1>:f     r20.0<1;1,0>:f    0xC2D20000:f                        //  ALU pipe: float; $306
(~f3.0) sel (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   0x7F800000:f                        //  ALU pipe: float; $307
        mul (32|M0)              acc2.0<1>:f   r20.0<1;1,0>:f    r4.0<1;1,0>:f    {Compacted}        //  ALU pipe: float; $308 R{} IR{}{E:2,E:2,},  R{} IR{}{O:10,O:2,},  {BC=1}
        math.inv (32|M0)         acc0.0<1>:f   acc0.0<1;1,0>:f                                       //  ALU pipe: math; $309
        mul (32|M0)              r32.0<1>:f    acc2.0<1;1,0>:f   acc0.0<1;1,0>:f  {Compacted}        //  ALU pipe: float; $310
        sel (32|M0)   (ge)f0.0   r20.0<1>:f    r22.0<1;1,0>:f    (abs)r32.0<1;1,0>:f {F@1}           //  ALU pipe: float; $311
// B025: Preds:{B024, B007},  Succs:{B026, B027}
_0_066:
        join (32|M0)                         L4448                                                   // 
L4448:
(W)     mov (32|M0)              r4.0<1>:f     0xFF800000:f                               {$4.src}   //  ALU pipe: float; $313
        mov (32|M0)              r4.0<1>:f     r20.0<1;1,0>:f                   {Compacted,F@2}      //  ALU pipe: float; $314
(W)     mov (16|M0)              r7.0<1>:ud    r4.0<2;1,0>:ud                   {Compacted,F@1}      //  ALU pipe: int; $317
(W)     mov (16|M0)              r6.0<1>:ud    r4.1<2;1,0>:ud                   {Compacted}          //  ALU pipe: int; $317
(W)     sel (16|M0)   (ge)f0.0   r4.0<1>:f     r7.0<1;1,0>:f     r6.0<1;1,0>:f    {I@1}              //  ALU pipe: float; $317
(W)     mov (8|M0)               r6.0<1>:ud    r4.0<2;1,0>:ud                   {Compacted,F@1}      //  ALU pipe: int; $320
(W)     mov (8|M0)               r4.0<1>:ud    r4.1<2;1,0>:ud                   {Compacted}          //  ALU pipe: int; $320
(W)     sel (8|M0)    (ge)f0.0   r4.0<1>:f     r6.0<1;1,0>:f     r4.0<1;1,0>:f    {Compacted,I@1}    //  ALU pipe: float; $320
        mov (32|M0)              r6.0<1>:ud    r4.0<1;4,0>:ud                   {F@1}                //  ALU pipe: int; $322
        mul (32|M0)              acc0.0<1>:f   r6.0<1;1,0>:f     0x3B124925:f               {I@1}    //  ALU pipe: float; $322
        sel (32|M0)   (ge)f0.0   r6.0<1>:f     acc0.0<1;1,0>:f   0x36924925:f                        //  ALU pipe: float; $323
        add (32|M0)              r4.0<1>:d     r6.0<1;1,0>:d     -8388608:d               {F@1}      //  ALU pipe: int; $324
        cmp (32|M0)   (lt)f3.0   null<1>:ud    r4.0<1;1,0>:ud    0x7E000001:ud              {I@1}    //  ALU pipe: int; $325
(f3.0)  goto (32|M0)                         _0_083            _0_083                                // $326
// B026: [inDivergent],  Preds:{B025},  Succs:{B028}
_0_084:
        cmp (32|M0)   (lt)f3.0   null<1>:ud    r6.0<1;1,0>:ud    0x800000:ud                         //  ALU pipe: int; $329
        mul (32|M0)              acc0.0<1>:f   r6.0<1;1,0>:f     0x5F800000:f                        //  ALU pipe: float; $328
(f3.0)  sel (32|M0)              r4.0<1>:f     acc0.0<1;1,0>:f   r6.0<1;1,0>:f    {I@3}              //  ALU pipe: float; $330
        add (32|M0)              r8.0<1>:d     r4.0<1;1,0>:d     8388607:d               {F@1}       //  ALU pipe: int; $331
        shr (32|M0)              acc0.0<1>:ud  r8.0<1;1,0>:ud    23:w               {I@1}            //  ALU pipe: int; $332
        sel (32|M0)   (lt)f0.0   r4.0<1>:ud    acc0.0<1;1,0>:ud  0xFF:uw                             //  ALU pipe: int; $333
(W)     mov (1|M0)               r2.0<1>:f     0x1F800000:f                               {Compacted} //  ALU pipe: float; $335
        shl (32|M0)              r6.0<1>:d     r4.0<1;1,0>:d     23:w               {Compacted,I@1}  //  ALU pipe: int; $334
(f3.0)  sel (32|M0)              acc0.0<1>:f   r2.0<0;1,0>:f     0x3F800000:f               {F@1}    //  ALU pipe: float; $335
        mul (32|M0)              r4.0<1>:f     acc0.0<1;1,0>:f   r6.0<1;1,0>:f    {I@1}              //  ALU pipe: float; $336
        math.inv (32|M0)         r16.0<1>:f    r4.0<1;1,0>:f                    {F@1}                //  ALU pipe: math; $337
        goto (32|M0)                         _0_083            _0_085                                // $338
// B027: [inDivergent],  Preds:{B025},  Succs:{B028}
_0_083:
        join (32|M0)                         _0_085                                                  // 
L4816:
        add (32|M0)              r4.0<1>:d     r6.0<1;1,0>:d     8388607:d               {M@1}       //  ALU pipe: int; $340
        and (32|M0)              acc0.0<1>:d   r4.0<1;1,0>:d     -8388608:d               {I@1}      //  ALU pipe: int; $341
        add (32|M0)              r16.0<1>:d    -acc0.0<1;1,0>:d  2130706432:d                        //  ALU pipe: int; $342
// B028: Preds:{B027, B026},  Succs:{B029, B038}
_0_085:
        join (32|M0)                         L4880                                                   // 
L4880:
(~f2.0) goto (32|M0)                         _0_086            _0_086                                // $344
// B029: [inDivergent],  Preds:{B028},  Succs:{B030, B037}
_0_087:
        and (32|M0)   (eq)f3.0   null<1>:d     r44.0<1;1,0>:d    3:w                                 //  ALU pipe: int; $346
(~f3.0) goto (32|M0)                         _0_088            _0_088                                // $348
// B030: [inDivergent],  Preds:{B029},  Succs:{B031, B037}
_0_089:
(W)     mov (1|M0)               f3.0<1>:ud    r2.11<0;1,0>:ud                  {Compacted}          //  ALU pipe: int; $350
(~f3.0) goto (32|M0)                         _0_088            _0_088                                // $350
// B031: [inDivergent],  Preds:{B030},  Succs:{B032}
_0_090:
        mov (32|M0)              r14.0<1>:d    0:w                               {Compacted}         //  ALU pipe: int; $352
        mov (32|M0)              r12.0<1>:d    r2.13<0;1,0>:d                   {Compacted}          //  ALU pipe: int; $353
// B032: [inDivergent],  Preds:{B032, B031},  Succs:{B033, B032}
_0_091:
        add (32|M0)              r6.0<1>:d     r14.0<1;1,0>:d    r12.0<1;1,0>:d   {Compacted,I@1}    //  ALU pipe: int; $355
        shr (32|M0)              r10.0<1>:ud   r6.0<1;1,0>:ud    1:w               {I@1}             //  ALU pipe: int; $356
(W)     mov (1|M0)               s0.2<1>:q     r3.0<0;1,0>:q                                         //  ALU pipe: int; $357
        add (32|M0)              acc0.0<1>:d   r10.0<1;1,0>:d    1:w               {I@2}             //  ALU pipe: int; $358
        sendg.ugm (32|M0)        r8       r10:2  null:0  s0.16  0x100000001000 {I@2,$8} // rd:128 B; load.ugm.d32.a32u [s0.16+0x4*src0] // $357
        cmp (32|M0)   (gt)f2.0   null<1>:d     r8.0<1;1,0>:d     r40.0<1;1,0>:d   {$8.dst}           //  ALU pipe: int; $359 R{} IR{}{E:4,E:4,},  R{} IR{}{O:4,O:4,},  {BC=2}
(f2.0)  mov (32|M0)              r12.0<1>:f    r10.0<1;1,0>:f                                        //  ALU pipe: float; $360
(~f2.0) mov (32|M0)              r14.0<1>:d    acc0.0<1;1,0>:d                                       //  ALU pipe: int; $361
        cmp (32|M0)   (lt)f2.0   null<1>:d     r14.0<1;1,0>:d    r12.0<1;1,0>:d   {A@1}              //  ALU pipe: int; $362
(f2.0)  goto.b (32|M0)                       _0_092            _0_091                                // $363
// B033: [inDivergent],  Preds:{B032},  Succs:{B034, B037}
_0_092:
        join (32|M0)                         _0_088                                                  // 
L5136:
        cmp (32|M0)   (gt)f2.0   null<1>:d     r14.0<1;1,0>:d    r3.4<0;1,0>:d                       //  ALU pipe: int; $366
(~f2.0) cmp (32|M0)   (lt)f2.0   null<1>:d     r14.0<1;1,0>:d    1:w                                 //  ALU pipe: int; $367
        add (32|M0)              acc0.0<1>:d   r14.0<1;1,0>:d    -1:w                                //  ALU pipe: int; $365
(~f2.0) sel (32|M0)              r10.0<1>:d    acc0.0<1;1,0>:d   -1:w                                //  ALU pipe: int; $369
        cmp (32|M0)   (lt)f3.0   null<1>:d     r10.0<1;1,0>:d    0:w               {I@1}             //  ALU pipe: int; $370
(f3.0)  goto (32|M0)                         _0_088            _0_088                                // $371
// B034: [inDivergent],  Preds:{B033},  Succs:{B035, B037}
_0_093:
        add3 (32|M0)             r12.0<1>:d    r3.4<0;0>:d       r10.0<1;0>:d      1:w               //  ALU pipe: int; $378
(W)     mov (1|M0)               s0.2<1>:q     r3.0<0;1,0>:q                                         //  ALU pipe: int; $376
        asr (32|M0)              r8.0<1>:d     r44.0<1;1,0>:d    2:w                                 //  ALU pipe: int; $374
        shr (32|M0)              r14.0<1>:ud   r4.0<1;1,0>:ud    23:w                                //  ALU pipe: int; $373
        mov (16|M16)             r6.0<1>:q     r13.0<1;1,0>:ud                  {I@4}                //  ALU pipe: int; $379
        mov (16|M0)              r4.0<1>:q     r12.0<1;1,0>:ud                                       //  ALU pipe: int; $379
        sendg.ugm (32|M0)        r18      r10:2  null:0  s0.16  0x100000001000 {I@5,$9} // rd:128 B; load.ugm.d32.a32u [s0.16+0x4*src0] // $376
        add (32|M0)              r12.0<1>:d    r10.0<1;1,0>:d    1:w                                 //  ALU pipe: int; $377
        mov (16|M0)              r44.0<2>:d    r8.0<1;1,0>:d                    {I@5}                //  ALU pipe: int; $386
        mov (16|M16)             r34.0<2>:d    r9.0<1;1,0>:d                                         //  ALU pipe: int; $386
        shl (32|M0)              r8.0<1>:q     r4.0<1;1,0>:q     2:w               {@4,$9.src}       //  ALU pipe: int; $380
        mov (32|M0)              r20.0<4>:b    r14.0<1;1,0>:d                                        //  ALU pipe: int; $375
        mov (16|M0)              r4.0<1>:q     r12.0<1;1,0>:ud                  {I@5}                //  ALU pipe: int; $393
        mov (16|M16)             r6.0<1>:q     r13.0<1;1,0>:ud                                       //  ALU pipe: int; $393
        add (32|M0)              r12.0<1>:q    r8.0<1;1,0>:q     r3.0<0;1,0>:q    {Compacted,I@4}    //  ALU pipe: int; $381
        shl (32|M0)              r8.0<1>:q     r4.0<1;1,0>:q     2:w               {Compacted,I@2}   //  ALU pipe: int; $394
        sendg.ugm (32|M0)        r4       r12:4  null:0  0x9080 {I@1,$10} // rd:256 B; load.ugm.d32x2.a64 [src0] // $382
        mov (32|M0)              r22.0<1>:b    r20.0<4;1,0>:b                                        //  ALU pipe: int; $375
        add (32|M0)              r28.0<1>:q    r8.0<1;1,0>:q     r3.5<0;1,0>:q    {Compacted}        //  ALU pipe: int; $395
        mov (32|M0)              r38.0<1>:ud   r22.0<1;1,0>:ub                  {I@2}                //  ALU pipe: int; $391
        sync.nop                             null                             {Compacted,$10.src}    // $383
        add (32|M0)              r14.0<1>:d    r40.0<1;1,0>:d    -r18.0<1;1,0>:d  {Compacted,$9.dst} //  ALU pipe: int; $383
        mov (16|M0)              r24.0<1>:q    r14.0<1;1,0>:d                   {Compacted,I@1}      //  ALU pipe: int; $389
        mov (16|M16)             r26.0<1>:q    r15.0<1;1,0>:d                   {Compacted}          //  ALU pipe: int; $389
        add (32|M0)              r12.0<1>:d    r6.0<1;1,0>:d     -r4.0<1;1,0>:d   {Compacted,$10.dst} //  ALU pipe: int; $384
        mov (16|M0)              r20.0<2>:d    r4.0<1;1,0>:d                                         //  ALU pipe: int; $385
        mov (16|M16)             r8.0<2>:d     r5.0<1;1,0>:d                                         //  ALU pipe: int; $385
        mul (16|M0)              r4.0<1>:q     r20.0<2;1,0>:d    r3.5<0;1,0>:d    {I@2}              //  ALU pipe: int; $385
        mul (16|M16)             r6.0<1>:q     r8.0<2;1,0>:d     r3.5<0;1,0>:d    {I@2}              //  ALU pipe: int; $385
        mov (16|M0)              r40.0<2>:d    r12.0<1;1,0>:d                                        //  ALU pipe: int; $386
        mov (16|M16)             r18.0<2>:d    r13.0<1;1,0>:d                                        //  ALU pipe: int; $386
        add (32|M0)              r20.0<1>:q    r3.1<0;1,0>:q     r4.0<1;1,0>:q    {I@3}              //  ALU pipe: int; $387
        mul (16|M0)              r8.0<1>:q     r44.0<2;1,0>:d    r40.0<2;1,0>:d   {I@3}              //  ALU pipe: int; $386
        mul (16|M16)             r10.0<1>:q    r34.0<2;1,0>:d    r18.0<2;1,0>:d   {I@3}              //  ALU pipe: int; $386 R{} IR{}{E:1,E:1,},  R{} IR{}{O:1,O:9,},  {BC=1}
        add (32|M0)              r4.0<1>:q     r20.0<1;1,0>:q    r8.0<1;1,0>:q    {Compacted,I@1}    //  ALU pipe: int; $388
        add (32|M0)              r20.0<1>:q    r4.0<1;1,0>:q     r24.0<1;1,0>:q   {Compacted,I@1}    //  ALU pipe: int; $390
        sendg.ugm (32|M0)        null     r20:4  r38:2  0xA004 {I@1,$3} // rd:0 B; store.ugm.d8u32.a64 [src0] // $392
        sendg.ugm (32|M0)        r4       r28:4  null:0  0x9080 {$11} // rd:256 B; load.ugm.d32x2.a64 [src0] // $396
        add (32|M0)              r18.0<1>:d    r6.0<1;1,0>:d     -r4.0<1;1,0>:d   {$11.dst}          //  ALU pipe: int; $397
        cmp (32|M0)   (lt)f3.0   null<1>:d     r18.0<1;1,0>:d    r12.0<1;1,0>:d   {I@1}              //  ALU pipe: int; $399
        add3 (32|M0)             acc0.0<1>:d   r6.0<1;0>:d       -r4.0<1;0>:d      -1:w               //  ALU pipe: int; $398
(f3.0)  cmp (32|M0)   (eq)f3.0   null<1>:d     r14.0<1;1,0>:d    acc0.0<1;1,0>:d                     //  ALU pipe: int; $400
(~f3.0) goto (32|M0)                         _0_088            _0_088                                // $402
// B035: Preds:{B034},  Succs:{B036}
_L_k0_0_preHeader:
_0_094:
// B036: [inDivergent],  Preds:{B035, B036},  Succs:{B037, B036}
        add (32|M0)              r8.0<1>:d     r18.0<1;1,0>:d    -r14.0<1;1,0>:d  {Compacted,$4.src} //  ALU pipe: int; $404
        add (32|M0)              r18.0<1>:d    r18.0<1;1,0>:d    1:w               {Compacted}       //  ALU pipe: int; $409
        mov (16|M0)              r4.0<1>:q     r8.0<1;1,0>:d                    {Compacted,I@2}      //  ALU pipe: int; $405
        mov (16|M16)             r6.0<1>:q     r9.0<1;1,0>:d                    {Compacted}          //  ALU pipe: int; $405
        cmp (32|M0)   (lt)f2.0   null<1>:d     r18.0<1;1,0>:d    r12.0<1;1,0>:d   {I@3}              //  ALU pipe: int; $410
        add (32|M0)              r8.0<1>:q     r20.0<1;1,0>:q    r4.0<1;1,0>:q    {I@2}              //  ALU pipe: int; $406 R{} IR{}{E:2,E:2,},  R{} IR{}{O:10,O:2,},  {BC=1}
        mov (32|M0)              r4.0<1>:ud    0x0:uw                                                //  ALU pipe: int; $407
        sendg.ugm (32|M0)        null     r8:4  r4:2  0xA004 {I@1,$4} // rd:0 B; store.ugm.d8u32.a64 [src0] // $408
(f2.0)  goto.b (32|M0)                       _0_088            _L_k0_0_preHeader                     // $411
// B037: [inDivergent],  Preds:{B036, B034, B033, B030, B029},  Succs:{B038}
_0_088:
        join (32|M0)                         _0_086                                                  // 
L5968:
        mul (32|M0)              acc0.0<1>:f   r58.0<1;1,0>:f    r16.0<1;1,0>:f                      //  ALU pipe: float; $413
        sel (32|M0)   (lt)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0x43E00000:f                        //  ALU pipe: float; $414
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0xC3E00000:f                        //  ALU pipe: float; $415
        mov (32|M0)              r6.0<2>:hf    acc0.0<1;1,0>:f                                       //  ALU pipe: int; $416
        mov (32|M0)              r8.0<1>:uw    r6.0<2;1,0>:uw                   {@1,$4.src}          //  ALU pipe: int; $416
        and (32|M0)   (eq)f3.0   null<1>:w     r8.0<1;1,0>:w     1:w               {I@1}             //  ALU pipe: int; $418
        mov (32|M0)              r6.0<1>:f     r8.0<1;1,0>:hf                                        //  ALU pipe: int; $417
        cmp (32|M0)   (gt)f2.0   null<1>:f     (abs)r6.0<1;1,0>:f  (abs)acc0.0<1;1,0>:f {I@1}        //  ALU pipe: float; $422
(f3.0)  cmp (32|M0)   (ne)f3.0   null<1>:f     acc0.0<1;1,0>:f   r6.0<1;1,0>:f                       //  ALU pipe: float; $420
(W)     mov (1|M0)               r2.0<1>:w     -1:w                                                  //  ALU pipe: int; $423
(W)     mov (1|M0)               s0.2<1>:q     r2.2<0;1,0>:q                                         //  ALU pipe: int; $567
(f2.0)  sel (32|M0)              r4.0<1>:w     r2.0<0;1,0>:w     1:w               {I@2}             //  ALU pipe: int; $423
(~f3.0) mov (32|M0)              r4.0<1>:w     0:w                                                   //  ALU pipe: int; $424
        add (32|M0)              r4.0<1>:w     r4.0<1;1,0>:w     r8.0<1;1,0>:w    {I@1}              //  ALU pipe: int; $425
(W)     mov (32|M0)              r24.0<1>:hf8  r4.0<1;1,0>:hf                   {I@1}                //  ALU pipe: int; $426
        mul (32|M0)              acc0.0<1>:f   r56.0<1;1,0>:f    r16.0<1;1,0>:f                      //  ALU pipe: float; $427
        sel (32|M0)   (lt)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0x43E00000:f                        //  ALU pipe: float; $428
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0xC3E00000:f                        //  ALU pipe: float; $429
        mov (32|M0)              r6.0<2>:hf    acc0.0<1;1,0>:f                  {F@4}                //  ALU pipe: int; $430
        mov (32|M0)              r8.0<1>:uw    r6.0<2;1,0>:uw                   {I@1}                //  ALU pipe: int; $430
        and (32|M0)   (eq)f2.0   null<1>:w     r8.0<1;1,0>:w     1:w               {I@1}             //  ALU pipe: int; $432
        mov (32|M0)              r6.0<1>:f     r8.0<1;1,0>:hf                                        //  ALU pipe: int; $431
        cmp (32|M0)   (gt)f3.0   null<1>:f     (abs)r6.0<1;1,0>:f  (abs)acc0.0<1;1,0>:f {I@1}        //  ALU pipe: float; $436
(f2.0)  cmp (32|M0)   (ne)f2.0   null<1>:f     acc0.0<1;1,0>:f   r6.0<1;1,0>:f                       //  ALU pipe: float; $434
(f3.0)  sel (32|M0)              r4.0<1>:w     r2.0<0;1,0>:w     1:w                                 //  ALU pipe: int; $437
(~f2.0) mov (32|M0)              r4.0<1>:w     0:w                                                   //  ALU pipe: int; $438
        add (32|M0)              r4.0<1>:w     r4.0<1;1,0>:w     r8.0<1;1,0>:w    {I@1}              //  ALU pipe: int; $439
        sync.nop                             null                             {Compacted,I@1}        // $440
(W)     mov (32|M0)              r22.0<1>:hf8  r4.0<1;1,0>:hf                   {$3.src}             //  ALU pipe: int; $440
        mul (32|M0)              acc0.0<1>:f   r54.0<1;1,0>:f    r16.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $441
        sel (32|M0)   (lt)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0x43E00000:f                        //  ALU pipe: float; $442
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0xC3E00000:f                        //  ALU pipe: float; $443
        mov (32|M0)              r6.0<2>:hf    acc0.0<1;1,0>:f                  {F@4}                //  ALU pipe: int; $444
        mov (32|M0)              r8.0<1>:uw    r6.0<2;1,0>:uw                   {I@1}                //  ALU pipe: int; $444
        and (32|M0)   (eq)f3.0   null<1>:w     r8.0<1;1,0>:w     1:w               {I@1}             //  ALU pipe: int; $446
        mov (32|M0)              r6.0<1>:f     r8.0<1;1,0>:hf                                        //  ALU pipe: int; $445
        cmp (32|M0)   (gt)f2.0   null<1>:f     (abs)r6.0<1;1,0>:f  (abs)acc0.0<1;1,0>:f {I@1}        //  ALU pipe: float; $450
(f3.0)  cmp (32|M0)   (ne)f3.0   null<1>:f     acc0.0<1;1,0>:f   r6.0<1;1,0>:f                       //  ALU pipe: float; $448
(f2.0)  sel (32|M0)              r4.0<1>:w     r2.0<0;1,0>:w     1:w                                 //  ALU pipe: int; $451
(~f3.0) mov (32|M0)              r4.0<1>:w     0:w                                                   //  ALU pipe: int; $452
        add (32|M0)              r4.0<1>:w     r4.0<1;1,0>:w     r8.0<1;1,0>:w    {I@1}              //  ALU pipe: int; $453
(W)     mov (32|M0)              r21.0<1>:hf8  r4.0<1;1,0>:hf                   {I@1}                //  ALU pipe: int; $454
        mul (32|M0)              acc0.0<1>:f   r52.0<1;1,0>:f    r16.0<1;1,0>:f                      //  ALU pipe: float; $455
        sel (32|M0)   (lt)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0x43E00000:f                        //  ALU pipe: float; $456
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0xC3E00000:f                        //  ALU pipe: float; $457
        mov (32|M0)              r6.0<2>:hf    acc0.0<1;1,0>:f                  {F@4}                //  ALU pipe: int; $458
        mov (32|M0)              r8.0<1>:uw    r6.0<2;1,0>:uw                   {I@1}                //  ALU pipe: int; $458
        and (32|M0)   (eq)f2.0   null<1>:w     r8.0<1;1,0>:w     1:w               {I@1}             //  ALU pipe: int; $460
        mov (32|M0)              r6.0<1>:f     r8.0<1;1,0>:hf                                        //  ALU pipe: int; $459
        cmp (32|M0)   (gt)f3.0   null<1>:f     (abs)r6.0<1;1,0>:f  (abs)acc0.0<1;1,0>:f {I@1}        //  ALU pipe: float; $464
(f2.0)  cmp (32|M0)   (ne)f2.0   null<1>:f     acc0.0<1;1,0>:f   r6.0<1;1,0>:f                       //  ALU pipe: float; $462
(f3.0)  sel (32|M0)              r4.0<1>:w     r2.0<0;1,0>:w     1:w                                 //  ALU pipe: int; $465
(~f2.0) mov (32|M0)              r4.0<1>:w     0:w                                                   //  ALU pipe: int; $466
        add (32|M0)              r4.0<1>:w     r4.0<1;1,0>:w     r8.0<1;1,0>:w    {I@1}              //  ALU pipe: int; $467
(W)     mov (32|M0)              r20.0<1>:hf8  r4.0<1;1,0>:hf                   {I@1}                //  ALU pipe: int; $468
        mul (32|M0)              acc0.0<1>:f   r50.0<1;1,0>:f    r16.0<1;1,0>:f                      //  ALU pipe: float; $469
        sel (32|M0)   (lt)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0x43E00000:f                        //  ALU pipe: float; $470
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0xC3E00000:f                        //  ALU pipe: float; $471
        mov (32|M0)              r6.0<2>:hf    acc0.0<1;1,0>:f                  {F@4}                //  ALU pipe: int; $472
        mov (32|M0)              r8.0<1>:uw    r6.0<2;1,0>:uw                   {I@1}                //  ALU pipe: int; $472
        and (32|M0)   (eq)f3.0   null<1>:w     r8.0<1;1,0>:w     1:w               {I@1}             //  ALU pipe: int; $474
        mov (32|M0)              r6.0<1>:f     r8.0<1;1,0>:hf                                        //  ALU pipe: int; $473
        cmp (32|M0)   (gt)f2.0   null<1>:f     (abs)r6.0<1;1,0>:f  (abs)acc0.0<1;1,0>:f {I@1}        //  ALU pipe: float; $478
(f3.0)  cmp (32|M0)   (ne)f3.0   null<1>:f     acc0.0<1;1,0>:f   r6.0<1;1,0>:f                       //  ALU pipe: float; $476
(f2.0)  sel (32|M0)              r4.0<1>:w     r2.0<0;1,0>:w     1:w                                 //  ALU pipe: int; $479
(~f3.0) mov (32|M0)              r4.0<1>:w     0:w                                                   //  ALU pipe: int; $480
        add (32|M0)              r4.0<1>:w     r4.0<1;1,0>:w     r8.0<1;1,0>:w    {I@1}              //  ALU pipe: int; $481
(W)     mov (32|M0)              r19.0<1>:hf8  r4.0<1;1,0>:hf                   {I@1}                //  ALU pipe: int; $482
        mul (32|M0)              acc0.0<1>:f   r48.0<1;1,0>:f    r16.0<1;1,0>:f                      //  ALU pipe: float; $483 R{} IR{}{E:0,E:0,},  R{} IR{}{O:8,O:8,},  {BC=2}
        sel (32|M0)   (lt)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0x43E00000:f                        //  ALU pipe: float; $484
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0xC3E00000:f                        //  ALU pipe: float; $485
        mov (32|M0)              r6.0<2>:hf    acc0.0<1;1,0>:f                  {F@4}                //  ALU pipe: int; $486
        mov (32|M0)              r8.0<1>:uw    r6.0<2;1,0>:uw                   {I@1}                //  ALU pipe: int; $486
        and (32|M0)   (eq)f2.0   null<1>:w     r8.0<1;1,0>:w     1:w               {I@1}             //  ALU pipe: int; $488
        mov (32|M0)              r6.0<1>:f     r8.0<1;1,0>:hf                                        //  ALU pipe: int; $487
        cmp (32|M0)   (gt)f3.0   null<1>:f     (abs)r6.0<1;1,0>:f  (abs)acc0.0<1;1,0>:f {I@1}        //  ALU pipe: float; $492
(f2.0)  cmp (32|M0)   (ne)f2.0   null<1>:f     acc0.0<1;1,0>:f   r6.0<1;1,0>:f                       //  ALU pipe: float; $490
(f3.0)  sel (32|M0)              r4.0<1>:w     r2.0<0;1,0>:w     1:w                                 //  ALU pipe: int; $493
(~f2.0) mov (32|M0)              r4.0<1>:w     0:w                                                   //  ALU pipe: int; $494
        add (32|M0)              r4.0<1>:w     r4.0<1;1,0>:w     r8.0<1;1,0>:w    {I@1}              //  ALU pipe: int; $495
(W)     mov (32|M0)              r18.0<1>:hf8  r4.0<1;1,0>:hf                   {I@1}                //  ALU pipe: int; $496
        mul (32|M0)              acc0.0<1>:f   r46.0<1;1,0>:f    r16.0<1;1,0>:f                      //  ALU pipe: float; $497
        sel (32|M0)   (lt)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0x43E00000:f                        //  ALU pipe: float; $498
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0xC3E00000:f                        //  ALU pipe: float; $499
        mov (32|M0)              r6.0<2>:hf    acc0.0<1;1,0>:f                  {F@4}                //  ALU pipe: int; $500
        mov (32|M0)              r8.0<1>:uw    r6.0<2;1,0>:uw                   {I@1}                //  ALU pipe: int; $500
        and (32|M0)   (eq)f3.0   null<1>:w     r8.0<1;1,0>:w     1:w               {I@1}             //  ALU pipe: int; $502
        mov (32|M0)              r6.0<1>:f     r8.0<1;1,0>:hf                                        //  ALU pipe: int; $501
        cmp (32|M0)   (gt)f2.0   null<1>:f     (abs)r6.0<1;1,0>:f  (abs)acc0.0<1;1,0>:f {I@1}        //  ALU pipe: float; $506
(f3.0)  cmp (32|M0)   (ne)f3.0   null<1>:f     acc0.0<1;1,0>:f   r6.0<1;1,0>:f                       //  ALU pipe: float; $504
(f2.0)  sel (32|M0)              r4.0<1>:w     r2.0<0;1,0>:w     1:w                                 //  ALU pipe: int; $507
(~f3.0) mov (32|M0)              r4.0<1>:w     0:w                                                   //  ALU pipe: int; $508
        add (32|M0)              r4.0<1>:w     r4.0<1;1,0>:w     r8.0<1;1,0>:w    {I@1}              //  ALU pipe: int; $509
(W)     mov (32|M0)              r23.0<1>:hf8  r4.0<1;1,0>:hf                   {I@1}                //  ALU pipe: int; $510
        mul (32|M0)              acc0.0<1>:f   r32.0<1;1,0>:f    r16.0<1;1,0>:f                      //  ALU pipe: float; $511 R{} IR{}{E:0,E:0,},  R{} IR{}{O:0,O:8,},  {BC=1}
        sel (32|M0)   (lt)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0x43E00000:f                        //  ALU pipe: float; $512
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0xC3E00000:f                        //  ALU pipe: float; $513
        mov (32|M0)              r6.0<2>:hf    acc0.0<1;1,0>:f                  {F@4}                //  ALU pipe: int; $514
        mov (32|M0)              r8.0<1>:uw    r6.0<2;1,0>:uw                   {I@1}                //  ALU pipe: int; $514
        and (32|M0)   (eq)f2.0   null<1>:w     r8.0<1;1,0>:w     1:w               {I@1}             //  ALU pipe: int; $516
        mov (32|M0)              r6.0<1>:f     r8.0<1;1,0>:hf                                        //  ALU pipe: int; $515
        cmp (32|M0)   (gt)f3.0   null<1>:f     (abs)r6.0<1;1,0>:f  (abs)acc0.0<1;1,0>:f {I@1}        //  ALU pipe: float; $520
(f2.0)  cmp (32|M0)   (ne)f2.0   null<1>:f     acc0.0<1;1,0>:f   r6.0<1;1,0>:f                       //  ALU pipe: float; $518
(f3.0)  sel (32|M0)              r4.0<1>:w     r2.0<0;1,0>:w     1:w                                 //  ALU pipe: int; $521
(~f2.0) mov (32|M0)              r4.0<1>:w     0:w                                                   //  ALU pipe: int; $522
        add (32|M0)              r4.0<1>:w     r4.0<1;1,0>:w     r8.0<1;1,0>:w    {I@1}              //  ALU pipe: int; $523
(W)     mov (32|M0)              r9.0<1>:hf8   r4.0<1;1,0>:hf                   {I@1}                //  ALU pipe: int; $524
        mov (16|M0)              r8.0<1>:d     r9.0<1;1,0>:ub                   {I@1}                //  ALU pipe: int; $525
        mov (16|M0)              r4.0<1>:q     r8.0<1;1,0>:d                    {Compacted,I@1}      //  ALU pipe: int; $525
        mov (16|M16)             r8.0<1>:d     r9.16<1;1,0>:ub                                       //  ALU pipe: int; $525
        mov (16|M16)             r6.0<1>:q     r8.0<1;1,0>:d                    {Compacted,A@1}      //  ALU pipe: int; $525
        shl (32|M0)              r8.0<1>:q     r4.0<1;1,0>:q     56:w               {Compacted,I@1}  //  ALU pipe: int; $526
        mov (16|M0)              r4.0<1>:d     r23.0<1;1,0>:ub                                       //  ALU pipe: int; $527
        mov (16|M0)              r12.0<1>:q    r4.0<1;1,0>:d                    {Compacted,I@1}      //  ALU pipe: int; $527
        mov (16|M16)             r4.0<1>:d     r23.16<1;1,0>:ub                                      //  ALU pipe: int; $527
        mov (16|M16)             r14.0<1>:q    r4.0<1;1,0>:d                    {Compacted,I@1}      //  ALU pipe: int; $527
        shl (32|M0)              r4.0<1>:q     r12.0<1;1,0>:q    48:w               {Compacted,I@1}  //  ALU pipe: int; $528
        mov (16|M0)              r12.0<1>:d    r4.0<2;1,0>:d                    {Compacted,I@1}      //  ALU pipe: int; $529
        or (16|M0)               r16.0<1>:d    r8.0<2;1,0>:d     r12.0<1;1,0>:d   {Compacted,I@1}    //  ALU pipe: int; $529
        mov (16|M16)             r12.0<1>:d    r6.0<2;1,0>:d                    {Compacted}          //  ALU pipe: int; $530
        or (16|M16)              r17.0<1>:d    r10.0<2;1,0>:d    r12.0<1;1,0>:d   {Compacted,I@1}    //  ALU pipe: int; $530
        mov (16|M0)              r12.0<1>:d    r4.1<2;1,0>:d                    {Compacted}          //  ALU pipe: int; $531
        mov (16|M0)              r4.0<1>:d     r18.0<1;1,0>:ub                                       //  ALU pipe: int; $533
        or (16|M0)               r14.0<1>:d    r8.1<2;1,0>:d     r12.0<1;1,0>:d   {Compacted,I@2}    //  ALU pipe: int; $531
        mov (16|M16)             r12.0<1>:d    r6.1<2;1,0>:d                    {Compacted}          //  ALU pipe: int; $532
        mov (16|M0)              r8.0<1>:q     r4.0<1;1,0>:d                    {Compacted,I@3}      //  ALU pipe: int; $533
        mov (16|M16)             r4.0<1>:d     r18.16<1;1,0>:ub                                      //  ALU pipe: int; $533
        or (16|M16)              r15.0<1>:d    r10.1<2;1,0>:d    r12.0<1;1,0>:d   {Compacted,I@3}    //  ALU pipe: int; $532
        mov (16|M16)             r10.0<1>:q    r4.0<1;1,0>:d                    {Compacted,I@2}      //  ALU pipe: int; $533
        shl (32|M0)              r4.0<1>:q     r8.0<1;1,0>:q     40:w               {Compacted,I@1}  //  ALU pipe: int; $534
        mov (16|M0)              r8.0<1>:d     r4.0<2;1,0>:d                    {Compacted,I@1}      //  ALU pipe: int; $535
        or (16|M0)               acc0.0<1>:d   r16.0<1;1,0>:d    r8.0<1;1,0>:d    {I@1}              //  ALU pipe: int; $535
        mov (16|M16)             r8.0<1>:d     r6.0<2;1,0>:d                                         //  ALU pipe: int; $536
        or (16|M16)              acc1.0<1>:d   r17.0<1;1,0>:d    r8.0<1;1,0>:d    {I@1}              //  ALU pipe: int; $536
        mov (16|M0)              r8.0<1>:d     r4.1<2;1,0>:d                    {Compacted}          //  ALU pipe: int; $537
        or (16|M0)               acc2.0<1>:d   r14.0<1;1,0>:d    r8.0<1;1,0>:d    {I@1}              //  ALU pipe: int; $537
        mov (16|M0)              r4.0<1>:d     r19.0<1;1,0>:ub                                       //  ALU pipe: int; $539
        mov (16|M16)             r8.0<1>:d     r6.1<2;1,0>:d                    {Compacted}          //  ALU pipe: int; $538
        or (16|M16)              acc3.0<1>:d   r15.0<1;1,0>:d    r8.0<1;1,0>:d    {I@1}              //  ALU pipe: int; $538
        mov (16|M0)              r8.0<1>:q     r4.0<1;1,0>:d                    {Compacted}          //  ALU pipe: int; $539
        mov (16|M16)             r4.0<1>:d     r19.16<1;1,0>:ub                                      //  ALU pipe: int; $539
        mov (16|M16)             r10.0<1>:q    r4.0<1;1,0>:d                    {Compacted,I@1}      //  ALU pipe: int; $539
        shl (32|M0)              r4.0<1>:q     r8.0<1;1,0>:q     32:w               {Compacted,I@1}  //  ALU pipe: int; $540
        mov (16|M0)              r8.0<1>:d     r4.0<2;1,0>:d                    {Compacted,I@1}      //  ALU pipe: int; $541
        or (16|M0)               acc0.0<1>:d   acc0.0<1;1,0>:d   r8.0<1;1,0>:d    {I@1}              //  ALU pipe: int; $541
        mov (16|M16)             r8.0<1>:d     r6.0<2;1,0>:d                    {Compacted}          //  ALU pipe: int; $542
        or (16|M16)              acc1.0<1>:d   acc1.0<1;1,0>:d   r8.0<1;1,0>:d    {I@1}              //  ALU pipe: int; $542
        mov (16|M0)              r8.0<1>:d     r4.1<2;1,0>:d                    {Compacted}          //  ALU pipe: int; $543
        or (16|M0)               acc2.0<1>:d   acc2.0<1;1,0>:d   r8.0<1;1,0>:d    {I@1}              //  ALU pipe: int; $543
        mov (16|M0)              r4.0<1>:d     r20.0<1;1,0>:ub                                       //  ALU pipe: int; $545
        mov (16|M16)             r8.0<1>:d     r6.1<2;1,0>:d                    {Compacted}          //  ALU pipe: int; $544
        or (16|M16)              acc3.0<1>:d   acc3.0<1;1,0>:d   r8.0<1;1,0>:d    {I@1}              //  ALU pipe: int; $544
        mov (16|M0)              r8.0<1>:q     r4.0<1;1,0>:d                    {Compacted}          //  ALU pipe: int; $545
        mov (16|M16)             r4.0<1>:d     r20.16<1;1,0>:ub                                      //  ALU pipe: int; $545
        mov (16|M16)             r10.0<1>:q    r4.0<1;1,0>:d                    {Compacted,I@1}      //  ALU pipe: int; $545
        shl (32|M0)              r4.0<1>:q     r8.0<1;1,0>:q     24:w               {Compacted,I@1}  //  ALU pipe: int; $546
        mov (16|M0)              r8.0<1>:d     r4.0<2;1,0>:d                    {Compacted,I@1}      //  ALU pipe: int; $547
        or (16|M0)               acc0.0<1>:d   acc0.0<1;1,0>:d   r8.0<1;1,0>:d    {I@1}              //  ALU pipe: int; $547
        mov (16|M16)             r8.0<1>:d     r6.0<2;1,0>:d                    {Compacted}          //  ALU pipe: int; $548
        or (16|M16)              acc1.0<1>:d   acc1.0<1;1,0>:d   r8.0<1;1,0>:d    {I@1}              //  ALU pipe: int; $548
        mov (16|M0)              r8.0<1>:d     r4.1<2;1,0>:d                    {Compacted}          //  ALU pipe: int; $549
        or (16|M0)               acc2.0<1>:d   acc2.0<1;1,0>:d   r8.0<1;1,0>:d    {I@1}              //  ALU pipe: int; $549
        mov (16|M16)             r8.0<1>:d     r6.1<2;1,0>:d                    {Compacted}          //  ALU pipe: int; $550
        or (16|M16)              acc3.0<1>:d   acc3.0<1;1,0>:d   r8.0<1;1,0>:d    {I@1}              //  ALU pipe: int; $550
        mov (16|M0)              r8.0<1>:d     r21.0<1;1,0>:ub                                       //  ALU pipe: int; $551
        mov (16|M0)              r4.0<1>:q     r8.0<1;1,0>:d                    {Compacted,I@1}      //  ALU pipe: int; $551
        mov (16|M16)             r8.0<1>:d     r21.16<1;1,0>:ub                                      //  ALU pipe: int; $551
        mov (16|M16)             r6.0<1>:q     r8.0<1;1,0>:d                    {Compacted,I@1}      //  ALU pipe: int; $551
        shl (32|M0)              r8.0<1>:q     r4.0<1;1,0>:q     16:w               {Compacted,I@1}  //  ALU pipe: int; $552
        mov (16|M0)              r4.0<1>:d     r22.0<1;1,0>:ub                                       //  ALU pipe: int; $553
        mov (16|M0)              r12.0<1>:q    r4.0<1;1,0>:d                    {Compacted,I@1}      //  ALU pipe: int; $553
        mov (16|M16)             r4.0<1>:d     r22.16<1;1,0>:ub                                      //  ALU pipe: int; $553
        mov (16|M16)             r14.0<1>:q    r4.0<1;1,0>:d                    {Compacted,I@1}      //  ALU pipe: int; $553
        shl (32|M0)              r4.0<1>:q     r12.0<1;1,0>:q    8:w               {Compacted,I@1}   //  ALU pipe: int; $554
        mov (16|M0)              r14.0<1>:d    r4.0<2;1,0>:d                    {Compacted,I@1}      //  ALU pipe: int; $555
        mov (16|M0)              r12.0<1>:d    r4.1<2;1,0>:d                    {Compacted}          //  ALU pipe: int; $557
        mov (16|M0)              r4.0<1>:d     r8.0<2;1,0>:d                                         //  ALU pipe: int; $559
        or (16|M0)               r20.0<1>:d    acc0.0<1;1,0>:d   r4.0<1;1,0>:d    {I@1}              //  ALU pipe: int; $559
        mov (16|M16)             r4.0<1>:d     r10.0<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $560
        mov (16|M16)             r15.0<1>:d    r6.0<2;1,0>:d                    {Compacted}          //  ALU pipe: int; $556
        mov (16|M16)             r13.0<1>:d    r6.1<2;1,0>:d                    {Compacted}          //  ALU pipe: int; $558
        or (16|M16)              r21.0<1>:d    acc1.0<1;1,0>:d   r4.0<1;1,0>:d    {I@3}              //  ALU pipe: int; $560
        mov (16|M16)             r6.0<1>:d     r10.1<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $562
        mov (16|M0)              r4.0<1>:d     r8.1<2;1,0>:d                                         //  ALU pipe: int; $561
        or (16|M16)              acc0.0<1>:d   acc3.0<1;1,0>:d   r6.0<1;1,0>:d    {I@2}              //  ALU pipe: int; $562
        or (16|M0)               acc1.0<1>:d   acc2.0<1;1,0>:d   r4.0<1;1,0>:d    {I@2}              //  ALU pipe: int; $561
        mov (32|M0)              r8.0<1>:d     r24.0<1;1,0>:ub                                       //  ALU pipe: int; $565
        or (16|M16)              r7.0<1>:d     acc0.0<1;1,0>:d   r13.0<1;1,0>:d                      //  ALU pipe: int; $564
        or (16|M0)               r6.0<1>:d     acc1.0<1;1,0>:d   r12.0<1;1,0>:d                      //  ALU pipe: int; $563
        bfn.(s0|s1|s2) (32|M0)   r4.0<1>:ud    r20.0<1;0>:ud     r14.0<1;0>:ud     r8.0<1>:ud       {I@3} //  ALU pipe: int; $566 R{} IR{}{E:2,E:7,E:4,},  R{} IR{}{O:10,O:7,O:4,},  {BC=2}
        sendg.ugm (32|M0)        null     r42:2  r4:4  s0.16  0x100000001084 {I@1,$5} // rd:0 B; store.ugm.d32x2.a32u [s0.16+0x8*src0] // $567
// B038: Preds:{B037, B028},  Succs:{B039, B004}
_0_086:
        join (32|M0)                         L8656                                                   // 
L8656:
(W)     add (1|M0)               r2.3<1>:d     r2.3<0;1,0>:d     r3.6<0;1,0>:d                       //  ALU pipe: int; $569
(W)     cmp (32|M0)   (lt)f2.0   null<1>:d     r2.3<0;1,0>:d     r2.10<0;1,0>:d   {I@1}              //  ALU pipe: int; $570
(W&f2.0) jmpi                                _0_060                                                  // $571
// B039: Preds:{B038, B002},  Succs:{}
_0_058:
(W)     sendg.gtwy (1|M0)        null     r0:1  null:0  0x0 {EOT,$12} // rd:0 B; end of thread       // $573
L8720:
(W)     mov (16|M0)              null<1>:ud    0x19D105D4:ud                                         // 
(W)     mov (16|M0)              null<1>:ud    0x645D2FC8:ud                                         // 
(W)     mov (16|M0)              null<1>:ud    0x0:ud                                                // 
(W)     mov (16|M0)              null<1>:ud    0x11:ud                                               // 
//.BankConflicts: 14
//.ByteRMWs: 1
//
//.numALUInst: 564
//.accSubDef: 164
//.accSubUse: 197
//.accSubCandidateDef: 164
//.accSubCandidateUse: 197
//
//
//.singlePipeAtOneDistNum: 127
//.allAtOneDistNum: 12
//.syncInstCount: 4
//.tokenReuseCount: 0
//.AfterWriteTokenDepCount: 9
//.AfterReadTokenDepCount: 12
