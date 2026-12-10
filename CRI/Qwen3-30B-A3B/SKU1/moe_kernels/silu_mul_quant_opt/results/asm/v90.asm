//.kernel _ZN22__sycl_kernel_silu_opt18silu_mxfp8_moe_optILi1ELb1ELi1ELb0ELb0ELi1ELi0EEEvPhS1_PKN4sycl3_V13ext6oneapi8bfloat16EiiPKiiiSA_
//.platform XE3P_CRI
//.thread_config numGRF=96, numAcc=4, numSWSB=32
//.options_string "-emitCrossThreadOffR0Reloc -hashmovs 3227098037 751100009 -hashmovs1 0 95 "
//.instCount 368
//.RA type	LOCAL_ROUND_ROBIN_BC_RA
//.git-hash bd0ad0a5ffc33574f282d221aa21172f89134223
// .inputs
// +----------+----------+--------+----------+------------------+
// | id       | type     |  bytes | at       | from             |
// +----------+----------+--------+----------+------------------+
// | V0045    | :uq      |    0x8 | r1       | inline+0x0       |
// | V0046    | :uq      |    0x8 | r1+0x8   | inline+0x8       |
// | V0034    | :uq      |    0x8 | r1+0x10  | inline+0x10      |
// | V0358    | :uq      |    0x8 | r1+0x18  | inline+0x18      |
// | V0035    | :uq      |    0x8 | r1+0x20  | inline+0x20      |
// | V0038    | :uq      |    0x8 | r1+0x28  | inline+0x28      |
// | V0359    | :uq      |    0x8 | r1+0x30  | inline+0x30      |
// | V0036    | :d       |    0x4 | r1+0x38  | inline+0x38      |
// | V0037    | :d       |    0x4 | r1+0x3C  | inline+0x3C      |
// | V0039    | :d       |    0x4 | r2       | cti+0x0          |
// | V0360    | :d       |    0x4 | r2+0x4   | cti+0x4          |
// | V0043    | :d x 3   |    0xC | r2+0x8   | cti+0x8          |
// +----------+----------+--------+----------+------------------+
// B000: Preds:{},  Succs:{B001}
cross_thread_prolog:
(W)     mov (1|M0)               s0.3<1>:uq    0x0:uq                                                //  R_SYM_ADDR_32: __INTEL_PATCH_CROSS_THREAD_OFFSET_OFF_R0; ALU pipe: S0; 
(W)     sendg.ugm (1|M0)         r2       r1:1  null:0  s0.24  0x289600 {A@1,$0} // rd:32 B; load.ugm.d32x8t.a64.ovf.ca.ca.uc [s0.24+src0] // 
// B001: Preds:{B000},  Succs:{B002, B010}
// _main_0:
(W)     mov (16|M0)              r66.0<1>:ud   r0.0<1;1,0>:ud                   {Compacted}          //  ALU pipe: int; $1
(W)     or (1|M0)                cr0.0<1>:ud   cr0.0<0;1,0>:ud   0x400004C0:ud              {A@1}    // $1
(W)     mov (1|M0)               r3.0<1>:f     r2.0<0;1,0>:f                    {Compacted,A@1,$0.dst} //  ALU pipe: float; $3
(W)     mov (1|M0)               s0.2<1>:q     r1.5<0;1,0>:q                                         //  ALU pipe: int; $4
(W)     mov (1|M0)               r7.0<1>:b     r66.8<0;1,0>:b                   {I@3}                //  ALU pipe: int; $8
(W)     sendg.ugm (1|M0)         r4       r3:1  null:0  s0.16  0x100000005400 {A@1,$1} // rd:4 B; load.ugm.d32t.a32s [s0.16+0x4*src0] // $4
(W)     mov (1|M0)               r10.0<1>:d    r7.0<0;1,0>:ub                   {I@1}                //  ALU pipe: int; $10
(W)     shl (1|M0)               acc0.0<1>:d   r66.1<0;1,0>:d    8:w               {Compacted}       //  ALU pipe: int; $9
(W)     shl (1|M0)               acc1.0<1>:d   r10.0<0;1,0>:d    5:w               {Compacted,I@2}   //  ALU pipe: int; $11
(W)     add (1|M0)               r67.0<1>:d    acc0.0<0;1,0>:d   acc1.0<0;1,0>:d                     //  ALU pipe: int; $12
(W)     sel (1|M0)    (ge)f0.0   r5.0<1>:d     r4.0<0;1,0>:d     0:w               {Compacted,$1.dst} //  ALU pipe: int; $5
(W)     sel (1|M0)    (lt)f0.0   r6.0<1>:d     r5.0<0;1,0>:d     r1.15<0;1,0>:d   {Compacted,I@1}    //  ALU pipe: int; $6
(W)     mul (1|M0)               r2.1<1>:d     r6.0<0;1,0>:d     r1.14<0;1,0>:d   {I@1}              //  ALU pipe: int; $7
(W)     cmp (32|M0)   (lt)f0.0   null<1>:d     r67.0<0;1,0>:d    r2.1<0;1,0>:d    {I@1}              //  ALU pipe: int; $13
(W&~f0.0) jmpi                               _0_013                                                  // $14
// B002: Preds:{B001},  Succs:{B003}
_0_014:
(W)     mov (8|M0)               r4.0<1>:w     0x76543210:v                                          //  ALU pipe: int; $16
(W)     asr (1|M0)               r67.1<1>:d    r1.14<0;1,0>:d    31:w                                //  ALU pipe: int; $20
(W)     add (8|M0)               r4.8<1>:w     r4.0<1;1,0>:w     8:w               {I@2}             //  ALU pipe: int; $17
(W)     cmp (32|M0)   (eq)f0.0   null<1>:d     r1.14<0;1,0>:d    0:w                                 //  ALU pipe: int; $19
(W)     add (16|M0)              r4.16<1>:w    r4.0<1;1,0>:w     16:w               {I@2}            //  ALU pipe: int; $18
        mov (32|M0)              r70.0<1>:d    r4.0<1;1,0>:uw                   {I@1}                //  ALU pipe: int; $23
(W)     add (1|M0)               r6.0<1>:d     r67.1<0;1,0>:d    r1.14<0;1,0>:d   {Compacted}        //  ALU pipe: int; $21
(W)     xor (1|M0)               r67.2<1>:d    r6.0<0;1,0>:d     r67.1<0;1,0>:d   {Compacted,I@1}    //  ALU pipe: int; $22
// B003: Preds:{B009, B002},  Succs:{B004, B005}
_0_015:
        add (32|M0)              r79.0<1>:d    r67.0<0;1,0>:d    r70.0<1;1,0>:d   {Compacted,$2.src} //  ALU pipe: int; $25
(W&~f0.0) jmpi                               _0_016                                                  // $26
// B004: Preds:{B003},  Succs:{B006}
_0_017:
        mov (32|M0)              r68.0<1>:d    -1:w                               {Compacted}        //  ALU pipe: int; $28
(W)     jmpi                                 _0_018                                                  // $29
// B005: Preds:{B003},  Succs:{B006}
_0_016:
        asr (32|M0)              r4.0<1>:d     r79.0<1;1,0>:d    31:w               {I@4}            //  ALU pipe: int; $31
        add (32|M0)              acc0.0<1>:d   r4.0<1;1,0>:d     r79.0<1;1,0>:d   {I@1}              //  ALU pipe: int; $32
        xor (32|M0)              r9.0<1>:d     acc0.0<1;1,0>:d   r4.0<1;1,0>:d                       //  ALU pipe: int; $33
(W)     xor (1|M0)               cr0.0<1>:ud   cr0.0<0;1,0>:ud   0x30:uw              {A@1}          // $34
(W)     mov (1|M0)               r12.0<1>:f    r67.2<0;1,0>:ud                  {A@1}                //  ALU pipe: int; $35
(W)     mov (1|M0)               acc0.0<1>:f   0xB4C00000:f                               {I@3}      //  ALU pipe: float; $40
(W)     math.inv (1|M0)          acc1.0<1>:f   r12.0<0;1,0>:f                   {I@1}                //  ALU pipe: math; $39
        mov (32|M0)              r16.0<1>:f    r9.0<1;1,0>:ud                                        //  ALU pipe: int; $38
(W)     mad (1|M0)               r21.0<1>:f    acc1.0<0;0>:f     acc0.0<0;0>:f     acc1.0<0>:f       //  ALU pipe: float; $40
        mov (32|M0)              r28.0<1>:ud   r16.0<1;1,0>:f                   {I@1}                //  ALU pipe: int; $42
        mul (32|M0)              r22.0<1>:f    r16.0<1;1,0>:f    r21.0<0;1,0>:f   {Compacted,F@1}    //  ALU pipe: float; $41
(W)     mov (1|M0)               r14.0<1>:ud   r12.0<0;1,0>:f                                        //  ALU pipe: int; $36
        add (32|M0)              r30.0<1>:d    r9.0<1;1,0>:d     -r28.0<1;1,0>:d  {Compacted,I@2}    //  ALU pipe: int; $43
        mov (32|M0)              r32.0<1>:ud   r22.0<1;1,0>:f                   {F@1}                //  ALU pipe: int; $44
(W)     add (1|M0)               r15.0<1>:d    r67.2<0;1,0>:d    -r14.0<0;1,0>:d  {I@3}              //  ALU pipe: int; $37
        mov (32|M0)              r35.0<1>:f    r30.0<1;1,0>:ud                  {I@3}                //  ALU pipe: int; $46
        mov (32|M0)              r39.0<1>:f    r32.0<1;1,0>:ud                  {I@3}                //  ALU pipe: int; $47
(W)     mov (1|M0)               r34.0<1>:f    r15.0<0;1,0>:ud                  {I@3}                //  ALU pipe: int; $45
        mad (32|M0)              acc0.0<1>:f   r16.0<1;0>:f      r39.0<1;0>:f      -r12.0<0>:f      {I@2} //  ALU pipe: float; $49
        mad (32|M0)              acc2.0<1>:f   r35.0<1;0>:f      r39.0<1;0>:f      -r34.0<0>:f      {I@1} //  ALU pipe: float; $51
        add (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   acc2.0<1;1,0>:f  {Compacted}        //  ALU pipe: float; $52
        mul (32|M0)              r48.0<1>:f    r21.0<0;1,0>:f    acc0.0<1;1,0>:f  {Compacted}        //  ALU pipe: float; $53
(W)     xor (1|M0)               cr0.0<1>:ud   cr0.0<0;1,0>:ud   0x30:uw              {A@1}          // $54
        mov (32|M0)              r51.0<1>:ud   r48.0<1;1,0>:f                   {A@1}                //  ALU pipe: int; $55
        add (32|M0)              r54.0<1>:d    r51.0<1;1,0>:d    r32.0<1;1,0>:d   {I@1}              //  ALU pipe: int; $56
        mad (32|M0)              r60.0<1>:d    r9.0<1;0>:d       r54.0<1;0>:d      -r67.2<0>:d      {I@1} //  ALU pipe: int; $58
        cmp (32|M0)   (ge)f2.0   r62.0<1>:ud   r60.0<1;1,0>:ud   r67.2<0;1,0>:ud  {I@1}              //  ALU pipe: int; $59
        xor (32|M0)              acc0.0<1>:d   r67.1<0;1,0>:d    r4.0<1;1,0>:d                       //  ALU pipe: int; $57
        add3 (32|M0)             r7.0<1>:d     r54.0<1;0>:d      acc0.0<1;0>:d     -r62.0<1>:d      {I@2} //  ALU pipe: int; $60
        bfn.(s0^s1^s2) (32|M0)   r68.0<1>:ud   r7.0<1;0>:ud      r67.1<0;0>:ud     r4.0<1>:ud       {I@1} //  ALU pipe: int; $61
// B006: Preds:{B005, B004},  Succs:{B007, B008}
_0_018:
        shl (32|M0)              acc0.0<1>:d   r68.0<1;1,0>:d    1:w               {Compacted,I@1}   //  ALU pipe: int; $65
        mul (32|M0)              r6.0<1>:d     r68.0<1;1,0>:d    r1.14<0;1,0>:d   {Compacted}        //  ALU pipe: int; $63
        mul (32|M0)              acc0.0<1>:d   acc0.0<1;1,0>:d   r1.14<0;1,0>:d                      //  ALU pipe: int; $66
        add3 (32|M0)             r16.0<1>:d    acc0.0<1;0>:d     r79.0<1;0>:d      -r6.0<1>:d       {I@2} //  ALU pipe: int; $67
(W)     mov (1|M0)               s0.2<1>:q     r1.4<0;1,0>:q                                         //  ALU pipe: int; $68
        add (32|M0)              acc2.0<1>:d   r79.0<1;1,0>:d    -r6.0<1;1,0>:d                      //  ALU pipe: int; $64
        sendg.ugm (32|M0)        r20      r16:2  null:0  s0.16  0x100000005180 {I@2,$3} // rd:512 B; load.ugm.d32x4.a32s [s0.16+0x10*src0] // $68
        add3 (32|M0)             r18.0<1>:d    acc0.0<1;0>:d     acc2.0<1;0>:d     r1.14<0>:d        //  ALU pipe: int; $77
        sendg.ugm (32|M0)        r28      r18:2  null:0  s0.16  0x100000005180 {I@1,$4} // rd:512 B; load.ugm.d32x4.a32s [s0.16+0x10*src0] // $78
(W)     mov (32|M0)              r8.0<1>:f     0xFF800000:f                                          //  ALU pipe: float; $159
        mov (32|M0)              r37.0<1>:f    r20.0<2;1,0>:bf                  {$3.dst}             //  ALU pipe: int; $89
        mov (32|M0)              r39.0<1>:f    r20.1<2;1,0>:bf                                       //  ALU pipe: int; $98
        mul (32|M0)              acc0.0<1>:f   r37.0<1;1,0>:f    0xBFB8AA3B:f               {I@2}    //  ALU pipe: float; $89
        mul (32|M0)              acc2.0<1>:f   r39.0<1;1,0>:f    0xBFB8AA3B:f               {I@1}    //  ALU pipe: float; $98
        math.exp (32|M0)         acc0.0<1>:f   acc0.0<1;1,0>:f                                       //  ALU pipe: math; $90
        mov (32|M0)              r41.0<1>:f    r22.0<2;1,0>:bf                                       //  ALU pipe: int; $107
        math.exp (32|M0)         acc2.0<1>:f   acc2.0<1;1,0>:f                                       //  ALU pipe: math; $99
        add (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   0x3F800000:f               {Compacted} //  ALU pipe: float; $91
        mov (32|M0)              r11.0<1>:f    r24.1<2;1,0>:bf                  {M@3}                //  ALU pipe: int; $134
        mul (32|M0)              r48.0<1>:f    r41.0<1;1,0>:f    0xBFB8AA3B:f               {I@2}    //  ALU pipe: float; $107
        add (32|M0)              r46.0<1>:f    acc2.0<1;1,0>:f   0x3F800000:f               {Compacted} //  ALU pipe: float; $100
        math.inv (32|M0)         r56.0<1>:f    acc0.0<1;1,0>:f                                       //  ALU pipe: math; $92
        mov (32|M0)              r51.0<1>:f    r22.1<2;1,0>:bf                                       //  ALU pipe: int; $116
        mul (32|M0)              acc0.0<1>:f   r11.0<1;1,0>:f    0xBFB8AA3B:f               {A@1}    //  ALU pipe: float; $134
        math.exp (32|M0)         r64.0<1>:f    r48.0<1;1,0>:f                   {F@3}                //  ALU pipe: math; $108
        mul (32|M0)              acc2.0<1>:f   r51.0<1;1,0>:f    0xBFB8AA3B:f               {I@1}    //  ALU pipe: float; $116
        mov (32|M0)              r61.0<1>:f    r24.0<2;1,0>:bf                                       //  ALU pipe: int; $125
        math.exp (32|M0)         r14.0<1>:f    acc0.0<1;1,0>:f                                       //  ALU pipe: math; $135
        mul (32|M0)              acc0.0<1>:f   r61.0<1;1,0>:f    0xBFB8AA3B:f               {A@1}    //  ALU pipe: float; $125
        math.exp (32|M0)         r16.0<1>:f    acc2.0<1;1,0>:f                                       //  ALU pipe: math; $117
        mov (32|M0)              r43.0<1>:f    r26.0<2;1,0>:bf                                       //  ALU pipe: int; $143
        math.inv (32|M0)         r18.0<1>:f    r46.0<1;1,0>:f                   {@4,$4.src}          //  ALU pipe: math; $101
        add (32|M0)              acc2.0<1>:f   r64.0<1;1,0>:f    0x3F800000:f               {M@2}    //  ALU pipe: float; $109
        math.exp (32|M0)         r48.0<1>:f    acc0.0<1;1,0>:f                                       //  ALU pipe: math; $126
        mul (32|M0)              acc0.0<1>:f   r43.0<1;1,0>:f    0xBFB8AA3B:f               {A@1}    //  ALU pipe: float; $143
        math.inv (32|M0)         r46.0<1>:f    acc2.0<1;1,0>:f                                       //  ALU pipe: math; $110
        add (32|M0)              acc2.0<1>:f   r16.0<1;1,0>:f    0x3F800000:f               {M@1}    //  ALU pipe: float; $118
        mov (32|M0)              r3.0<1>:f     r26.1<2;1,0>:bf                                       //  ALU pipe: int; $152
        math.exp (32|M0)         r24.0<1>:f    acc0.0<1;1,0>:f                                       //  ALU pipe: math; $144
        mul (32|M0)              acc0.0<1>:f   r3.0<1;1,0>:f     0xBFB8AA3B:f               {A@1}    //  ALU pipe: float; $152
        math.inv (32|M0)         r6.0<1>:f     acc2.0<1;1,0>:f                                       //  ALU pipe: math; $119
        add (32|M0)              acc2.0<1>:f   r48.0<1;1,0>:f    0x3F800000:f               {M@1}    //  ALU pipe: float; $127
        math.exp (32|M0)         r58.0<1>:f    acc0.0<1;1,0>:f                                       //  ALU pipe: math; $153
        add (32|M0)              acc0.0<1>:f   r14.0<1;1,0>:f    0x3F800000:f               {Compacted,M@1} //  ALU pipe: float; $136
        mul (32|M0)              r63.0<1>:f    r37.0<1;1,0>:f    r56.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $93
        math.inv (32|M0)         r48.0<1>:f    acc2.0<1;1,0>:f                  {F@3}                //  ALU pipe: math; $128
        mov (32|M0)              r20.0<1>:f    r28.0<2;1,0>:bf                  {$4.dst}             //  ALU pipe: int; $94
        math.inv (32|M0)         r16.0<1>:f    acc0.0<1;1,0>:f                                       //  ALU pipe: math; $137
        mul (32|M0)              acc0.0<1>:f   r39.0<1;1,0>:f    r18.0<1;1,0>:f   {Compacted,M@1}    //  ALU pipe: float; $102
        mul (32|M0)              r73.0<1>:f    r63.0<1;1,0>:f    r20.0<1;1,0>:f   {Compacted,A@1}    //  ALU pipe: float; $94
        mov (32|M0)              r56.0<1>:f    r28.1<2;1,0>:bf                                       //  ALU pipe: int; $103
        add (32|M0)              acc2.0<1>:f   r24.0<1;1,0>:f    0x3F800000:f               {Compacted} //  ALU pipe: float; $145
        mul (32|M0)              r13.0<1>:f    r41.0<1;1,0>:f    r46.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $111
        add (32|M0)              r22.0<1>:f    r58.0<1;1,0>:f    0x3F800000:f               {Compacted} //  ALU pipe: float; $154
        mul (32|M0)              r75.0<1>:f    acc0.0<1;1,0>:f   r56.0<1;1,0>:f   {Compacted,I@1}    //  ALU pipe: float; $103
        mov (32|M0)              r18.0<1>:f    r30.0<2;1,0>:bf                  {F@6}                //  ALU pipe: int; $112
        math.inv (32|M0)         r36.0<1>:f    acc2.0<1;1,0>:f                                       //  ALU pipe: math; $146
        sel (32|M0)   (ge)f0.0   acc2.0<1>:f   (abs)r73.0<1;1,0>:f  0x0:f            {A@1}           //  ALU pipe: float; $95
        mul (32|M0)              acc0.0<1>:f   r51.0<1;1,0>:f    r6.0<1;1,0>:f    {Compacted}        //  ALU pipe: float; $120
        mul (32|M0)              r45.0<1>:f    r61.0<1;1,0>:f    r48.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $129
        mov (32|M0)              r38.0<1>:f    r30.1<2;1,0>:bf                                       //  ALU pipe: int; $121
        mul (32|M0)              r77.0<1>:f    r13.0<1;1,0>:f    r18.0<1;1,0>:f   {A@2}              //  ALU pipe: float; $112
        math.inv (32|M0)         r48.0<1>:f    r22.0<1;1,0>:f                   {F@2}                //  ALU pipe: math; $155
        sel (32|M0)   (ge)f0.0   acc2.0<1>:f   acc2.0<1;1,0>:f   (abs)r75.0<1;1,0>:f                 //  ALU pipe: float; $104
        mov (32|M0)              r50.0<1>:f    r32.0<2;1,0>:bf                                       //  ALU pipe: int; $130
        mul (32|M0)              r81.0<1>:f    acc0.0<1;1,0>:f   r38.0<1;1,0>:f   {Compacted,I@2}    //  ALU pipe: float; $121
        mul (32|M0)              acc0.0<1>:f   r11.0<1;1,0>:f    r16.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $138
        sel (32|M0)   (ge)f0.0   acc2.0<1>:f   acc2.0<1;1,0>:f   (abs)r77.0<1;1,0>:f {F@4}           //  ALU pipe: float; $113
        mov (32|M0)              r58.0<1>:f    r32.1<2;1,0>:bf                                       //  ALU pipe: int; $139
        mul (32|M0)              r83.0<1>:f    r45.0<1;1,0>:f    r50.0<1;1,0>:f   {Compacted,I@2}    //  ALU pipe: float; $130
        mul (32|M0)              r63.0<1>:f    r43.0<1;1,0>:f    r36.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $147
        sel (32|M0)   (ge)f0.0   acc2.0<1>:f   acc2.0<1;1,0>:f   (abs)r81.0<1;1,0>:f {F@5}           //  ALU pipe: float; $122
        mov (32|M0)              r6.0<1>:f     r34.0<2;1,0>:bf                                       //  ALU pipe: int; $148
        mul (32|M0)              r85.0<1>:f    acc0.0<1;1,0>:f   r58.0<1;1,0>:f   {Compacted,I@2}    //  ALU pipe: float; $139
        mul (32|M0)              acc0.0<1>:f   r3.0<1;1,0>:f     r48.0<1;1,0>:f   {Compacted,M@1}    //  ALU pipe: float; $156
        sel (32|M0)   (ge)f0.0   acc2.0<1>:f   acc2.0<1;1,0>:f   (abs)r83.0<1;1,0>:f {F@5}           //  ALU pipe: float; $131
        mov (32|M0)              r16.0<1>:f    r34.1<2;1,0>:bf                                       //  ALU pipe: int; $157
        mul (32|M0)              r87.0<1>:f    r63.0<1;1,0>:f    r6.0<1;1,0>:f    {A@2}              //  ALU pipe: float; $148
        sel (32|M0)   (ge)f0.0   acc2.0<1>:f   acc2.0<1;1,0>:f   (abs)r85.0<1;1,0>:f {F@4}           //  ALU pipe: float; $140
        mul (32|M0)              r89.0<1>:f    acc0.0<1;1,0>:f   r16.0<1;1,0>:f   {Compacted,I@1}    //  ALU pipe: float; $157
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc2.0<1;1,0>:f   (abs)r87.0<1;1,0>:f {F@3}           //  ALU pipe: float; $149
        sel (32|M0)   (ge)f0.0   r8.0<1>:f     acc0.0<1;1,0>:f   (abs)r89.0<1;1,0>:f {F@2}           //  ALU pipe: float; $158
(W)     mov (16|M0)              r23.0<1>:ud   r8.0<2;1,0>:ud                   {Compacted,F@1}      //  ALU pipe: int; $163
(W)     mov (16|M0)              r26.0<1>:ud   r8.1<2;1,0>:ud                   {Compacted}          //  ALU pipe: int; $163
(W)     sel (16|M0)   (ge)f0.0   r8.0<1>:f     r23.0<1;1,0>:f    r26.0<1;1,0>:f   {I@1}              //  ALU pipe: float; $163
(W)     mov (8|M0)               r27.0<1>:ud   r8.0<2;1,0>:ud                   {Compacted,F@1}      //  ALU pipe: int; $166
(W)     mov (8|M0)               r28.0<1>:ud   r8.1<2;1,0>:ud                   {Compacted}          //  ALU pipe: int; $166
(W)     sel (8|M0)    (ge)f0.0   r29.0<1>:f    r27.0<1;1,0>:f    r28.0<1;1,0>:f   {Compacted,I@1}    //  ALU pipe: float; $166
        mov (32|M0)              r32.0<1>:ud   r29.0<1;4,0>:ud                  {F@1}                //  ALU pipe: int; $168
        mul (32|M0)              acc0.0<1>:f   r32.0<1;1,0>:f    0x3B124925:f               {I@1}    //  ALU pipe: float; $168
        sel (32|M0)   (ge)f0.0   r92.0<1>:f    acc0.0<1;1,0>:f   0x36924925:f                        //  ALU pipe: float; $169
        add (32|M0)              r36.0<1>:d    r92.0<1;1,0>:d    -8388608:d               {F@1}      //  ALU pipe: int; $170
        cmp (32|M0)   (lt)f3.0   null<1>:ud    r36.0<1;1,0>:ud   0x7E000001:ud              {I@1}    //  ALU pipe: int; $171
(f3.0)  goto (32|M0)                         _0_019            _0_019                                // $172
// B007: [inDivergent],  Preds:{B006},  Succs:{B009}
_0_020:
        cmp (32|M0)   (lt)f3.0   null<1>:ud    r92.0<1;1,0>:ud   0x800000:ud                         //  ALU pipe: int; $175
        mul (32|M0)              acc0.0<1>:f   r92.0<1;1,0>:f    0x5F800000:f                        //  ALU pipe: float; $174
(f3.0)  sel (32|M0)              r6.0<1>:f     acc0.0<1;1,0>:f   r92.0<1;1,0>:f                      //  ALU pipe: float; $176
        add (32|M0)              r8.0<1>:d     r6.0<1;1,0>:d     8388607:d               {F@1}       //  ALU pipe: int; $177
        shr (32|M0)              acc0.0<1>:ud  r8.0<1;1,0>:ud    23:w               {I@1}            //  ALU pipe: int; $178
        sel (32|M0)   (lt)f0.0   r12.0<1>:ud   acc0.0<1;1,0>:ud  0xFF:uw                             //  ALU pipe: int; $179
(W)     mov (1|M0)               r16.0<1>:f    0x1F800000:f                               {Compacted} //  ALU pipe: float; $181
        shl (32|M0)              r14.0<1>:d    r12.0<1;1,0>:d    23:w               {Compacted,I@1}  //  ALU pipe: int; $180
(f3.0)  sel (32|M0)              acc0.0<1>:f   r16.0<0;1,0>:f    0x3F800000:f               {F@1}    //  ALU pipe: float; $181
        mul (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   r14.0<1;1,0>:f   {I@1}              //  ALU pipe: float; $182
        math.inv (32|M0)         r94.0<1>:f    acc0.0<1;1,0>:f                                       //  ALU pipe: math; $183
        goto (32|M0)                         _0_019            _0_021                                // $184
// B008: [inDivergent],  Preds:{B006},  Succs:{B009}
_0_019:
        join (32|M0)                         _0_021                                                  // 
L2320:
        add (32|M0)              acc0.0<1>:d   r92.0<1;1,0>:d    8388607:d               {M@1}       //  ALU pipe: int; $186
        and (32|M0)              acc0.0<1>:d   acc0.0<1;1,0>:d   -8388608:d                          //  ALU pipe: int; $187
        add (32|M0)              r94.0<1>:d    -acc0.0<1;1,0>:d  2130706432:d                        //  ALU pipe: int; $188
// B009: Preds:{B008, B007},  Succs:{B010, B003}
_0_021:
        join (32|M0)                         L2384                                                   // 
L2384:
        mul (32|M0)              acc0.0<1>:f   r73.0<1;1,0>:f    r94.0<1;1,0>:f   {Compacted,I@2}    //  ALU pipe: float; $190
        sel (32|M0)   (lt)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0x43E00000:f                        //  ALU pipe: float; $191
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0xC3E00000:f                        //  ALU pipe: float; $192
        mul (32|M0)              acc2.0<1>:f   r75.0<1;1,0>:f    r94.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $204
        mov (32|M0)              r10.0<2>:hf   acc0.0<1;1,0>:f                                       //  ALU pipe: int; $193
        mov (32|M0)              r12.0<1>:uw   r10.0<2;1,0>:uw                  {I@1}                //  ALU pipe: int; $193
        sel (32|M0)   (lt)f0.0   acc2.0<1>:f   acc2.0<1;1,0>:f   0x43E00000:f                        //  ALU pipe: float; $205
        mov (32|M0)              r13.0<1>:f    r12.0<1;1,0>:hf                  {A@1}                //  ALU pipe: int; $194
        and (32|M0)   (eq)f2.0   null<1>:w     r12.0<1;1,0>:w    1:w                                 //  ALU pipe: int; $195
        sel (32|M0)   (ge)f0.0   acc2.0<1>:f   acc2.0<1;1,0>:f   0xC3E00000:f                        //  ALU pipe: float; $206
        mul (32|M0)              r34.0<1>:f    r77.0<1;1,0>:f    r94.0<1;1,0>:f                      //  ALU pipe: float; $218
        cmp (32|M0)   (gt)f1.0   null<1>:f     (abs)r13.0<1;1,0>:f  (abs)acc0.0<1;1,0>:f {I@2}       //  ALU pipe: float; $199
        mov (32|M0)              r26.0<2>:hf   acc2.0<1;1,0>:f                                       //  ALU pipe: int; $207
(W)     mov (1|M0)               r16.0<1>:w    -1:w                                                  //  ALU pipe: int; $200
(f2.0)  cmp (32|M0)   (ne)f2.0   null<1>:f     acc0.0<1;1,0>:f   r13.0<1;1,0>:f   {I@3}              //  ALU pipe: float; $197
        sel (32|M0)   (lt)f0.0   acc0.0<1>:f   r34.0<1;1,0>:f    0x43E00000:f               {F@3}    //  ALU pipe: float; $219
        mov (32|M0)              r28.0<1>:uw   r26.0<2;1,0>:uw                  {I@2}                //  ALU pipe: int; $207
(f1.0)  sel (32|M0)              r17.0<1>:w    r16.0<0;1,0>:w    1:w               {I@2}             //  ALU pipe: int; $200
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0xC3E00000:f                        //  ALU pipe: float; $220
        and (32|M0)   (eq)f1.0   null<1>:w     r28.0<1;1,0>:w    1:w               {A@2}             //  ALU pipe: int; $209
        mul (32|M0)              r48.0<1>:f    r81.0<1;1,0>:f    r94.0<1;1,0>:f                      //  ALU pipe: float; $232
        mov (32|M0)              r29.0<1>:f    r28.0<1;1,0>:hf                                       //  ALU pipe: int; $208
(~f2.0) mov (32|M0)              r17.0<1>:w    0:w                                                   //  ALU pipe: int; $201
        mov (32|M0)              r40.0<2>:hf   acc0.0<1;1,0>:f                                       //  ALU pipe: int; $221
        cmp (32|M0)   (gt)f2.0   null<1>:f     (abs)r29.0<1;1,0>:f  (abs)acc2.0<1;1,0>:f {I@3}       //  ALU pipe: float; $213
        sel (32|M0)   (lt)f0.0   r50.0<1>:f    r48.0<1;1,0>:f    0x43E00000:f               {F@2}    //  ALU pipe: float; $233
(f1.0)  cmp (32|M0)   (ne)f1.0   null<1>:f     acc2.0<1;1,0>:f   r29.0<1;1,0>:f                      //  ALU pipe: float; $211
        mov (32|M0)              r42.0<1>:uw   r40.0<2;1,0>:uw                  {I@1}                //  ALU pipe: int; $221
        sel (32|M0)   (ge)f0.0   acc2.0<1>:f   r50.0<1;1,0>:f    0xC3E00000:f               {F@2}    //  ALU pipe: float; $234
        and (32|M0)   (eq)f3.0   null<1>:w     r42.0<1;1,0>:w    1:w               {I@1}             //  ALU pipe: int; $223
        mul (32|M0)              r62.0<1>:f    r83.0<1;1,0>:f    r94.0<1;1,0>:f                      //  ALU pipe: float; $246
(f2.0)  sel (32|M0)              r31.0<1>:w    r16.0<0;1,0>:w    1:w                                 //  ALU pipe: int; $214
        mov (32|M0)              r43.0<1>:f    r42.0<1;1,0>:hf                                       //  ALU pipe: int; $222
        mov (32|M0)              r54.0<2>:hf   acc2.0<1;1,0>:f                                       //  ALU pipe: int; $235
(~f1.0) mov (32|M0)              r31.0<1>:w    0:w                                                   //  ALU pipe: int; $215
        cmp (32|M0)   (gt)f1.0   null<1>:f     (abs)r43.0<1;1,0>:f  (abs)acc0.0<1;1,0>:f {I@3}       //  ALU pipe: float; $227
        sel (32|M0)   (lt)f0.0   r64.0<1>:f    r62.0<1;1,0>:f    0x43E00000:f               {F@2}    //  ALU pipe: float; $247
(f3.0)  cmp (32|M0)   (ne)f3.0   null<1>:f     acc0.0<1;1,0>:f   r43.0<1;1,0>:f                      //  ALU pipe: float; $225
        mov (32|M0)              r56.0<1>:uw   r54.0<2;1,0>:uw                  {I@2}                //  ALU pipe: int; $235
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   r64.0<1;1,0>:f    0xC3E00000:f               {F@2}    //  ALU pipe: float; $248
        and (32|M0)   (eq)f2.0   null<1>:w     r56.0<1;1,0>:w    1:w               {I@1}             //  ALU pipe: int; $237
        mul (32|M0)              r14.0<1>:f    r85.0<1;1,0>:f    r94.0<1;1,0>:f                      //  ALU pipe: float; $260
(f1.0)  sel (32|M0)              r45.0<1>:w    r16.0<0;1,0>:w    1:w                                 //  ALU pipe: int; $228
        mov (32|M0)              r57.0<1>:f    r56.0<1;1,0>:hf                                       //  ALU pipe: int; $236
        mov (32|M0)              r6.0<2>:hf    acc0.0<1;1,0>:f                                       //  ALU pipe: int; $249
(~f3.0) mov (32|M0)              r45.0<1>:w    0:w                                                   //  ALU pipe: int; $229
        cmp (32|M0)   (gt)f3.0   null<1>:f     (abs)r57.0<1;1,0>:f  (abs)acc2.0<1;1,0>:f {I@3}       //  ALU pipe: float; $241
        sel (32|M0)   (lt)f0.0   r20.0<1>:f    r14.0<1;1,0>:f    0x43E00000:f               {F@2}    //  ALU pipe: float; $261
(f2.0)  cmp (32|M0)   (ne)f2.0   null<1>:f     acc2.0<1;1,0>:f   r57.0<1;1,0>:f                      //  ALU pipe: float; $239
        mov (32|M0)              r8.0<1>:uw    r6.0<2;1,0>:uw                   {I@2}                //  ALU pipe: int; $249
        sel (32|M0)   (ge)f0.0   acc2.0<1>:f   r20.0<1;1,0>:f    0xC3E00000:f               {F@2}    //  ALU pipe: float; $262
        and (32|M0)   (eq)f1.0   null<1>:w     r8.0<1;1,0>:w     1:w               {I@1}             //  ALU pipe: int; $251
        mul (32|M0)              r34.0<1>:f    r87.0<1;1,0>:f    r94.0<1;1,0>:f                      //  ALU pipe: float; $274
(f3.0)  sel (32|M0)              r59.0<1>:w    r16.0<0;1,0>:w    1:w                                 //  ALU pipe: int; $242
        mov (32|M0)              r9.0<1>:f     r8.0<1;1,0>:hf                                        //  ALU pipe: int; $250
        mov (32|M0)              r24.0<2>:hf   acc2.0<1;1,0>:f                                       //  ALU pipe: int; $263
(~f2.0) mov (32|M0)              r59.0<1>:w    0:w                                                   //  ALU pipe: int; $243
        cmp (32|M0)   (gt)f2.0   null<1>:f     (abs)r9.0<1;1,0>:f  (abs)acc0.0<1;1,0>:f {I@3}        //  ALU pipe: float; $255
        sel (32|M0)   (lt)f0.0   r36.0<1>:f    r34.0<1;1,0>:f    0x43E00000:f               {F@2}    //  ALU pipe: float; $275
(f1.0)  cmp (32|M0)   (ne)f1.0   null<1>:f     acc0.0<1;1,0>:f   r9.0<1;1,0>:f                       //  ALU pipe: float; $253
        mov (32|M0)              r26.0<1>:uw   r24.0<2;1,0>:uw                  {I@2}                //  ALU pipe: int; $263
        add (32|M0)              r31.0<1>:w    r31.0<1;1,0>:w    r28.0<1;1,0>:w                      //  ALU pipe: int; $216
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   r36.0<1;1,0>:f    0xC3E00000:f               {F@2}    //  ALU pipe: float; $276
        and (32|M0)   (eq)f3.0   null<1>:w     r26.0<1;1,0>:w    1:w               {I@2}             //  ALU pipe: int; $265
        mul (32|M0)              r48.0<1>:f    r89.0<1;1,0>:f    r94.0<1;1,0>:f                      //  ALU pipe: float; $288
(f2.0)  sel (32|M0)              r11.0<1>:w    r16.0<0;1,0>:w    1:w                                 //  ALU pipe: int; $256
        mov (32|M0)              r27.0<1>:f    r26.0<1;1,0>:hf                                       //  ALU pipe: int; $264
        mov (32|M0)              r40.0<2>:hf   acc0.0<1;1,0>:f                                       //  ALU pipe: int; $277
(~f1.0) mov (32|M0)              r11.0<1>:w    0:w                                                   //  ALU pipe: int; $257
        add (32|M0)              r45.0<1>:w    r45.0<1;1,0>:w    r42.0<1;1,0>:w                      //  ALU pipe: int; $230
        cmp (32|M0)   (gt)f1.0   null<1>:f     (abs)r27.0<1;1,0>:f  (abs)acc2.0<1;1,0>:f {I@4}       //  ALU pipe: float; $269
        sel (32|M0)   (lt)f0.0   r50.0<1>:f    r48.0<1;1,0>:f    0x43E00000:f               {F@2}    //  ALU pipe: float; $289
(f3.0)  cmp (32|M0)   (ne)f3.0   null<1>:f     acc2.0<1;1,0>:f   r27.0<1;1,0>:f                      //  ALU pipe: float; $267
        mov (32|M0)              r42.0<1>:uw   r40.0<2;1,0>:uw                  {I@3}                //  ALU pipe: int; $277
        sel (32|M0)   (ge)f0.0   acc2.0<1>:f   r50.0<1;1,0>:f    0xC3E00000:f               {F@2}    //  ALU pipe: float; $290
        and (32|M0)   (eq)f2.0   null<1>:w     r42.0<1;1,0>:w    1:w               {I@1}             //  ALU pipe: int; $279
(f1.0)  sel (32|M0)              r29.0<1>:w    r16.0<0;1,0>:w    1:w                                 //  ALU pipe: int; $270
        mov (32|M0)              r43.0<1>:f    r42.0<1;1,0>:hf                                       //  ALU pipe: int; $278
        mov (32|M0)              r54.0<2>:hf   acc2.0<1;1,0>:f                                       //  ALU pipe: int; $291
(~f3.0) mov (32|M0)              r29.0<1>:w    0:w                                                   //  ALU pipe: int; $271
        add (32|M0)              r59.0<1>:w    r59.0<1;1,0>:w    r56.0<1;1,0>:w                      //  ALU pipe: int; $244
        cmp (32|M0)   (gt)f3.0   null<1>:f     (abs)r43.0<1;1,0>:f  (abs)acc0.0<1;1,0>:f {I@4}       //  ALU pipe: float; $283
(f2.0)  cmp (32|M0)   (ne)f2.0   null<1>:f     acc0.0<1;1,0>:f   r43.0<1;1,0>:f                      //  ALU pipe: float; $281
        mov (32|M0)              r56.0<1>:uw   r54.0<2;1,0>:uw                  {I@3}                //  ALU pipe: int; $291
        and (32|M0)   (eq)f1.0   null<1>:w     r56.0<1;1,0>:w    1:w               {I@1}             //  ALU pipe: int; $293
(W)     mov (32|M0)              r46.0<1>:hf8  r45.0<1;1,0>:hf                                       //  ALU pipe: int; $231
        mov (32|M0)              r57.0<1>:f    r56.0<1;1,0>:hf                                       //  ALU pipe: int; $292
(f3.0)  sel (32|M0)              r45.0<1>:w    r16.0<0;1,0>:w    1:w                                 //  ALU pipe: int; $284
(~f2.0) mov (32|M0)              r45.0<1>:w    0:w                                                   //  ALU pipe: int; $285
        cmp (32|M0)   (gt)f2.0   null<1>:f     (abs)r57.0<1;1,0>:f  (abs)acc2.0<1;1,0>:f {I@3}       //  ALU pipe: float; $297
(f1.0)  cmp (32|M0)   (ne)f1.0   null<1>:f     acc2.0<1;1,0>:f   r57.0<1;1,0>:f                      //  ALU pipe: float; $295
(W)     mov (32|M0)              r60.0<1>:hf8  r59.0<1;1,0>:hf                                       //  ALU pipe: int; $245
(f2.0)  sel (32|M0)              r59.0<1>:w    r16.0<0;1,0>:w    1:w                                 //  ALU pipe: int; $298
(~f1.0) mov (32|M0)              r59.0<1>:w    0:w                                                   //  ALU pipe: int; $299
        add (32|M0)              r45.0<1>:w    r45.0<1;1,0>:w    r42.0<1;1,0>:w   {I@4}              //  ALU pipe: int; $286
        add (32|M0)              r59.0<1>:w    r59.0<1;1,0>:w    r56.0<1;1,0>:w   {I@2}              //  ALU pipe: int; $300
        add (32|M0)              r17.0<1>:w    r17.0<1;1,0>:w    r12.0<1;1,0>:w                      //  ALU pipe: int; $202
        add (32|M0)              r29.0<1>:w    r29.0<1;1,0>:w    r26.0<1;1,0>:w                      //  ALU pipe: int; $272
(W)     mov (32|M0)              r47.0<1>:hf8  r45.0<1;1,0>:hf                  {I@4}                //  ALU pipe: int; $287
(W)     mov (32|M0)              r61.0<1>:hf8  r59.0<1;1,0>:hf                  {I@4}                //  ALU pipe: int; $301
        add (32|M0)              r11.0<1>:w    r11.0<1;1,0>:w    r8.0<1;1,0>:w                       //  ALU pipe: int; $258
(W)     mov (32|M0)              r18.0<1>:hf8  r17.0<1;1,0>:hf                  {I@5}                //  ALU pipe: int; $203
        mov (16|M16)             r24.0<1>:d    r47.16<1;1,0>:ub                 {I@4}                //  ALU pipe: int; $304
        mov (16|M0)              r17.0<1>:d    r47.0<1;1,0>:ub                                       //  ALU pipe: int; $304
(W)     mov (32|M0)              r30.0<1>:hf8  r29.0<1;1,0>:hf                                       //  ALU pipe: int; $273
        mov (16|M0)              r62.0<1>:d    r61.0<1;1,0>:ub                  {I@6}                //  ALU pipe: int; $302
        mov (16|M16)             r8.0<1>:d     r61.16<1;1,0>:ub                                      //  ALU pipe: int; $302
        mov (16|M16)             r22.0<1>:q    r24.0<1;1,0>:d                   {Compacted,I@5}      //  ALU pipe: int; $304
        mov (16|M0)              r20.0<1>:q    r17.0<1;1,0>:d                   {Compacted,I@5}      //  ALU pipe: int; $304
(W)     mov (32|M0)              r12.0<1>:hf8  r11.0<1;1,0>:hf                                       //  ALU pipe: int; $259
        mov (16|M0)              r49.0<1>:d    r30.0<1;1,0>:ub                  {I@6}                //  ALU pipe: int; $310
        mov (16|M16)             r54.0<1>:d    r30.16<1;1,0>:ub                                      //  ALU pipe: int; $310
        mov (16|M0)              r4.0<1>:q     r62.0<1;1,0>:d                   {Compacted,I@7}      //  ALU pipe: int; $302
        mov (16|M16)             r6.0<1>:q     r8.0<1;1,0>:d                    {Compacted,I@7}      //  ALU pipe: int; $302
        shl (32|M0)              r25.0<1>:q    r20.0<1;1,0>:q    48:w               {Compacted,A@6}  //  ALU pipe: int; $305
        mov (16|M0)              r50.0<1>:q    r49.0<1;1,0>:d                   {Compacted,A@5}      //  ALU pipe: int; $310
        mov (16|M16)             r52.0<1>:q    r54.0<1;1,0>:d                   {Compacted,I@5}      //  ALU pipe: int; $310
        shl (32|M0)              r13.0<1>:q    r4.0<1;1,0>:q     56:w               {Compacted,I@4}  //  ALU pipe: int; $303
        mov (16|M0)              r7.0<1>:d     r12.0<1;1,0>:ub                                       //  ALU pipe: int; $316
        mov (16|M16)             r12.0<1>:d    r12.16<1;1,0>:ub                                      //  ALU pipe: int; $316
        mov (16|M0)              r34.0<1>:d    r25.0<2;1,0>:d                   {Compacted,I@6}      //  ALU pipe: int; $306
        mov (16|M16)             r38.0<1>:d    r27.0<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $307
        mov (16|M0)              r40.0<1>:d    r25.1<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $308
        mov (16|M16)             r48.0<1>:d    r27.1<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $309
        shl (32|M0)              r55.0<1>:q    r50.0<1;1,0>:q    40:w               {Compacted,A@1}  //  ALU pipe: int; $311
        mov (16|M0)              r8.0<1>:q     r7.0<1;1,0>:d                    {Compacted,I@7}      //  ALU pipe: int; $316
        mov (16|M16)             r10.0<1>:q    r12.0<1;1,0>:d                   {I@7}                //  ALU pipe: int; $316
        mov (16|M16)             r33.0<1>:d    r60.16<1;1,0>:ub                                      //  ALU pipe: int; $322
        mov (16|M0)              r27.0<1>:d    r60.0<1;1,0>:ub                                       //  ALU pipe: int; $322
        or (16|M0)               r36.0<1>:d    r13.0<2;1,0>:d    r34.0<1;1,0>:d   {Compacted,I@7}    //  ALU pipe: int; $306
        or (16|M16)              r37.0<1>:d    r15.0<2;1,0>:d    r38.0<1;1,0>:d   {Compacted,I@7}    //  ALU pipe: int; $307
        or (16|M0)               r42.0<1>:d    r13.1<2;1,0>:d    r40.0<1;1,0>:d   {Compacted,I@7}    //  ALU pipe: int; $308
        or (16|M16)              r43.0<1>:d    r15.1<2;1,0>:d    r48.0<1;1,0>:d   {Compacted,I@7}    //  ALU pipe: int; $309
        shl (32|M0)              r13.0<1>:q    r8.0<1;1,0>:q     32:w               {Compacted,I@7}  //  ALU pipe: int; $317
(W)     mov (32|M0)              r32.0<1>:hf8  r31.0<1;1,0>:hf                                       //  ALU pipe: int; $217
        mov (16|M0)              r49.0<1>:d    r46.0<1;1,0>:ub                                       //  ALU pipe: int; $328
        mov (16|M16)             r54.0<1>:d    r46.16<1;1,0>:ub                                      //  ALU pipe: int; $328
        mov (16|M0)              r59.0<1>:d    r55.0<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $312
        mov (16|M16)             r64.0<1>:d    r57.0<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $313
        mov (16|M0)              r28.0<1>:q    r27.0<1;1,0>:d                   {Compacted,I@7}      //  ALU pipe: int; $322
        mov (16|M16)             r30.0<1>:q    r33.0<1;1,0>:d                   {Compacted}          //  ALU pipe: int; $322
        mov (16|M0)              r3.0<1>:d     r55.1<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $314
        mov (16|M16)             r6.0<1>:d     r57.1<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $315
        mov (16|M0)              r17.0<1>:d    r13.0<2;1,0>:d                   {Compacted,I@7}      //  ALU pipe: int; $318
        mov (16|M16)             r22.0<1>:d    r15.0<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $319
        mov (16|M0)              r50.0<1>:q    r49.0<1;1,0>:d                   {Compacted,I@7}      //  ALU pipe: int; $328
        mov (16|M16)             r52.0<1>:q    r54.0<1;1,0>:d                   {Compacted,I@7}      //  ALU pipe: int; $328
        or (16|M0)               acc0.0<1>:d   r36.0<1;1,0>:d    r59.0<1;1,0>:d   {I@7}              //  ALU pipe: int; $312
        or (16|M16)              acc1.0<1>:d   r37.0<1;1,0>:d    r64.0<1;1,0>:d   {I@7}              //  ALU pipe: int; $313
        mov (16|M0)              r59.0<1>:d    r32.0<1;1,0>:ub                                       //  ALU pipe: int; $330
        shl (32|M0)              r34.0<1>:q    r28.0<1;1,0>:q    24:w               {Compacted,I@7}  //  ALU pipe: int; $323
        mov (16|M16)             r64.0<1>:d    r32.16<1;1,0>:ub                                      //  ALU pipe: int; $330
        mov (16|M0)              r23.0<1>:d    r13.1<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $320
        mov (16|M16)             r26.0<1>:d    r15.1<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $321
        or (16|M0)               acc2.0<1>:d   r42.0<1;1,0>:d    r3.0<1;1,0>:d                       //  ALU pipe: int; $314
        or (16|M16)              acc3.0<1>:d   r43.0<1;1,0>:d    r6.0<1;1,0>:d                       //  ALU pipe: int; $315
        shl (32|M0)              r55.0<1>:q    r50.0<1;1,0>:q    16:w               {Compacted,I@7}  //  ALU pipe: int; $329
        or (16|M0)               acc0.0<1>:d   acc0.0<1;1,0>:d   r17.0<1;1,0>:d                      //  ALU pipe: int; $318
        or (16|M16)              acc1.0<1>:d   acc1.0<1;1,0>:d   r22.0<1;1,0>:d                      //  ALU pipe: int; $319
        mov (16|M0)              r60.0<1>:q    r59.0<1;1,0>:d                   {Compacted,I@7}      //  ALU pipe: int; $330
        mov (16|M16)             r62.0<1>:q    r64.0<1;1,0>:d                   {Compacted,I@7}      //  ALU pipe: int; $330
        mov (16|M0)              r39.0<1>:d    r34.0<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $324
        mov (16|M16)             r48.0<1>:d    r36.1<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $327
        or (16|M0)               acc2.0<1>:d   acc2.0<1;1,0>:d   r23.0<1;1,0>:d   {I@7}              //  ALU pipe: int; $320
        mov (16|M16)             r42.0<1>:d    r36.0<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $325
        or (16|M16)              acc3.0<1>:d   acc3.0<1;1,0>:d   r26.0<1;1,0>:d                      //  ALU pipe: int; $321
        mov (16|M0)              r43.0<1>:d    r34.1<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $326
        shl (32|M0)              r3.0<1>:q     r60.0<1;1,0>:q    8:w               {Compacted,I@7}   //  ALU pipe: int; $331
        mov (16|M0)              r11.0<1>:d    r55.0<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $336
        mov (16|M16)             r14.0<1>:d    r57.0<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $337
        mov (16|M0)              r15.0<1>:d    r55.1<2;1,0>:d                                        //  ALU pipe: int; $338
        or (16|M0)               acc0.0<1>:d   acc0.0<1;1,0>:d   r39.0<1;1,0>:d   {I@7}              //  ALU pipe: int; $324
        or (16|M16)              acc1.0<1>:d   acc1.0<1;1,0>:d   r42.0<1;1,0>:d   {I@7}              //  ALU pipe: int; $325
        or (16|M16)              acc3.0<1>:d   acc3.0<1;1,0>:d   r48.0<1;1,0>:d                      //  ALU pipe: int; $327
        or (16|M0)               acc2.0<1>:d   acc2.0<1;1,0>:d   r43.0<1;1,0>:d   {I@7}              //  ALU pipe: int; $326
        mov (16|M16)             r20.0<1>:d    r57.1<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $339
        mov (32|M0)              r26.0<1>:d    r18.0<1;1,0>:ub                                       //  ALU pipe: int; $342
        mov (16|M0)              r7.0<1>:d     r3.0<2;1,0>:d                    {Compacted,I@7}      //  ALU pipe: int; $332
        mov (16|M16)             r8.0<1>:d     r5.0<2;1,0>:d                    {Compacted}          //  ALU pipe: int; $333
        mov (16|M0)              r9.0<1>:d     r3.1<2;1,0>:d                    {Compacted}          //  ALU pipe: int; $334
        mov (16|M16)             r10.0<1>:d    r5.1<2;1,0>:d                                         //  ALU pipe: int; $335
        or (16|M0)               r12.0<1>:d    acc0.0<1;1,0>:d   r11.0<1;1,0>:d                      //  ALU pipe: int; $336
        or (16|M16)              r13.0<1>:d    acc1.0<1;1,0>:d   r14.0<1;1,0>:d                      //  ALU pipe: int; $337
        or (16|M0)               acc0.0<1>:d   acc2.0<1;1,0>:d   r15.0<1;1,0>:d                      //  ALU pipe: int; $338
        or (16|M16)              acc1.0<1>:d   acc3.0<1;1,0>:d   r20.0<1;1,0>:d   {I@7}              //  ALU pipe: int; $339
(W)     add (1|M0)               r67.0<1>:d    r67.0<0;1,0>:d    r2.2<0;1,0>:d                       //  ALU pipe: int; $345
(W)     mov (1|M0)               s0.2<1>:q     r1.2<0;1,0>:q                                         //  ALU pipe: int; $344
        bfn.(s0|s1|s2) (32|M0)   r21.0<1>:ud   r12.0<1;0>:ud     r7.0<1;0>:ud      r26.0<1>:ud      {I@5} //  ALU pipe: int; $343
        or (16|M0)               r23.0<1>:d    acc0.0<1;1,0>:d   r9.0<1;1,0>:d                       //  ALU pipe: int; $340
        or (16|M16)              r24.0<1>:d    acc1.0<1;1,0>:d   r10.0<1;1,0>:d                      //  ALU pipe: int; $341
(W)     cmp (32|M0)   (lt)f1.0   null<1>:d     r67.0<0;1,0>:d    r2.1<0;1,0>:d    {I@5}              //  ALU pipe: int; $346
        sendg.ugm (32|M0)        null     r79:2  r21:4  s0.16  0x100000005084 {I@2,$2} // rd:0 B; store.ugm.d32x2.a32s [s0.16+0x8*src0] // $344
(W&f1.0) jmpi                                _0_015                                                  // $347
// B010: Preds:{B009, B001},  Succs:{}
_0_013:
(W)     sendg.gtwy (1|M0)        null     r0:1  null:0  0x0 {EOT,$5} // rd:0 B; end of thread        // $349
L5104:
(W)     mov (16|M0)              null<1>:ud    0xC0599BB5:ud                                         // 
(W)     mov (16|M0)              null<1>:ud    0x2CC4E069:ud                                         // 
(W)     mov (16|M0)              null<1>:ud    0x0:ud                                                // 
(W)     mov (16|M0)              null<1>:ud    0x5F:ud                                               // 
//.BankConflicts: 0
//.ByteRMWs: 0
//
//.numALUInst: 354
//.accSubDef: 72
//.accSubUse: 90
//.accSubCandidateDef: 104
//.accSubCandidateUse: 122
//
//
//.singlePipeAtOneDistNum: 48
//.allAtOneDistNum: 16
//.syncInstCount: 0
//.tokenReuseCount: 0
//.AfterWriteTokenDepCount: 4
//.AfterReadTokenDepCount: 2
