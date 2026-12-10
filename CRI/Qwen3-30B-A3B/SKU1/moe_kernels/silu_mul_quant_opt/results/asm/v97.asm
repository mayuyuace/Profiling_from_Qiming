//.kernel _ZN22__sycl_kernel_silu_opt19silu_mxfp8_moe_leanILi96ELi5ELb1ELi2EEEvPhS1_PKN4sycl3_V13ext6oneapi8bfloat16EiPKiii
//.platform XE3P_CRI
//.thread_config numGRF=96, numAcc=4, numSWSB=32
//.options_string "-emitCrossThreadOffR0Reloc -hashmovs 3227098037 751100009 -hashmovs1 0 94 "
//.instCount 226
//.RA type	LOCAL_ROUND_ROBIN_BC_RA
//.git-hash bd0ad0a5ffc33574f282d221aa21172f89134223
// .inputs
// +----------+----------+--------+----------+------------------+
// | id       | type     |  bytes | at       | from             |
// +----------+----------+--------+----------+------------------+
// | V0044    | :uq      |    0x8 | r1       | inline+0x0       |
// | V0034    | :uq      |    0x8 | r1+0x8   | inline+0x8       |
// | V0293    | :uq      |    0x8 | r1+0x10  | inline+0x10      |
// | V0035    | :uq      |    0x8 | r1+0x18  | inline+0x18      |
// | V0037    | :uq      |    0x8 | r1+0x20  | inline+0x20      |
// | V0036    | :d       |    0x4 | r1+0x28  | inline+0x28      |
// | V0038    | :d       |    0x4 | r1+0x2C  | inline+0x2C      |
// | V0294    | :d       |    0x4 | r1+0x30  | inline+0x30      |
// | V0042    | :d x 3   |    0xC | r1+0x34  | inline+0x34      |
// +----------+----------+--------+----------+------------------+
// B000: Preds:{},  Succs:{B001}
cross_thread_prolog:
(W)     mov (1|M0)               s0.3<1>:uq    0x0:uq                                                //  R_SYM_ADDR_32: __INTEL_PATCH_CROSS_THREAD_OFFSET_OFF_R0; ALU pipe: S0; 
// B001: Preds:{B000},  Succs:{B002, B007}
// _main_0:
(W)     mov (16|M0)              r66.0<1>:ud   r0.0<1;1,0>:ud                   {Compacted}          //  ALU pipe: int; $1
(W)     or (1|M0)                cr0.0<1>:ud   cr0.0<0;1,0>:ud   0x400004C0:ud              {A@1}    // $1
(W)     mov (1|M0)               r2.0<1>:d     r1.11<0;1,0>:d                   {Compacted,A@1}      //  ALU pipe: int; $3
(W)     mov (1|M0)               s0.2<1>:q     r1.4<0;1,0>:q                                         //  ALU pipe: int; $4
(W)     mov (1|M0)               r8.0<1>:b     r66.8<0;1,0>:b                   {I@4}                //  ALU pipe: int; $9
(W)     sendg.ugm (1|M0)         r4       r2:1  null:0  s0.16  0x100000005400 {A@2,$0} // rd:4 B; load.ugm.d32t.a32s [s0.16+0x4*src0] // $4
(W)     shl (1|M0)               acc0.0<1>:d   r66.1<0;1,0>:d    3:w                                 //  ALU pipe: int; $8
(W)     mov (1|M0)               r10.0<1>:d    r8.0<0;1,0>:ub                   {I@2}                //  ALU pipe: int; $10
(W)     add (1|M0)               r67.0<1>:d    acc0.0<0;1,0>:d   r10.0<0;1,0>:d   {I@1}              //  ALU pipe: int; $11
(W)     sel (1|M0)    (ge)f0.0   r5.0<1>:d     r4.0<0;1,0>:d     0:w               {Compacted,$0.dst} //  ALU pipe: int; $5
(W)     sel (1|M0)    (lt)f0.0   r6.0<1>:d     r5.0<0;1,0>:d     r1.10<0;1,0>:d   {Compacted,I@1}    //  ALU pipe: int; $6
(W)     mul (1|M0)               r68.0<1>:d    r6.0<0;1,0>:d     3:w               {I@1}             //  ALU pipe: int; $7
(W)     cmp (32|M0)   (lt)f1.0   null<1>:d     r67.0<0;1,0>:d    r68.0<0;1,0>:d   {I@1}              //  ALU pipe: int; $12
(W&~f1.0) jmpi                               _0_010                                                  // $13
// B002: Preds:{B001},  Succs:{B003}
_0_011:
(W)     mov (8|M0)               r2.0<1>:w     0x76543210:v                                          //  ALU pipe: int; $15
(W)     shr (1|M0)               r68.1<1>:ud   r1.13<0;1,0>:ud   5:w                                 //  ALU pipe: int; $18
(W)     add (8|M0)               r2.8<1>:w     r2.0<1;1,0>:w     8:w               {I@2}             //  ALU pipe: int; $16
(W)     mov (1|M0)               r67.1<1>:d    -8192:w                                               //  ALU pipe: int; $20
(W)     add (16|M0)              r2.16<1>:w    r2.0<1;1,0>:w     16:w               {I@2}            //  ALU pipe: int; $17
        mov (32|M0)              r69.0<1>:d    r2.0<1;1,0>:uw                   {I@1}                //  ALU pipe: int; $19
// B003: Preds:{B006, B002},  Succs:{B004, B005}
_0_012:
(W)     mullh (1|M0)             r2.0<1>:d     r67.0<0;1,0>:d    1431655766:d                        //  ALU pipe: int; $22
(W)     mov (1|M0)               s0.2<1>:q     r1.3<0;1,0>:q                    {$1.src}             //  ALU pipe: int; $29
(W)     mov (1|M0)               r7.0<1>:f     r3.0<0;1,0>:f                    {Compacted,I@2}      //  ALU pipe: float; $22
(W)     mov (32|M0)              r4.0<1>:f     0xFF800000:f                                          //  ALU pipe: float; $119
(W)     shr (1|M0)               r8.0<1>:ud    r7.0<0;1,0>:ud    31:w               {F@2}            //  ALU pipe: int; $23
(W)     add (1|M0)               r68.2<1>:d    r7.0<0;1,0>:d     r8.0<0;1,0>:d    {Compacted,I@1}    //  ALU pipe: int; $24
(W)     mad (1|M0)               acc0.0<1>:d   r67.0<0;0>:d      r68.2<0;0>:d      -3:w               {I@1} //  ALU pipe: int; $25
(W)     shl (1|M0)               r12.0<1>:d    acc0.0<0;1,0>:d   5:w                                 //  ALU pipe: int; $26
        or (32|M0)               r71.0<1>:d    r12.0<0;1,0>:d    r69.0<1;1,0>:d   {I@1}              //  ALU pipe: int; $27
        mad (32|M0)              r13.0<1>:d    r71.0<1;0>:d      r68.2<0;0>:d      192:w               {I@1} //  ALU pipe: int; $28
        sendg.ugm (32|M0)        r15      r13:2  null:0  s0.16  0x100000005180 {I@1,$2} // rd:512 B; load.ugm.d32x4.a32s [s0.16+0x10*src0] // $29
        sendg.ugm (32|M0)        r23      r13:2  null:0  s0.16  0x100060005180 {$3} // rd:512 B; load.ugm.d32x4.a32s [s0.16+0x10*src0+0x600] // $38
        mov (32|M0)              r31.0<1>:f    r15.0<2;1,0>:bf                  {$2.dst}             //  ALU pipe: int; $49
        mul (32|M0)              acc0.0<1>:f   r31.0<1;1,0>:f    0xBFB8AA3B:f               {I@1}    //  ALU pipe: float; $49
        math.exp (32|M0)         r48.0<1>:f    acc0.0<1;1,0>:f                                       //  ALU pipe: math; $50
        mov (32|M0)              r35.0<1>:f    r17.0<2;1,0>:bf                                       //  ALU pipe: int; $67
        mov (32|M0)              r33.0<1>:f    r15.1<2;1,0>:bf                                       //  ALU pipe: int; $58
        mul (32|M0)              acc2.0<1>:f   r35.0<1;1,0>:f    0xBFB8AA3B:f               {I@2}    //  ALU pipe: float; $67
        mul (32|M0)              acc0.0<1>:f   r33.0<1;1,0>:f    0xBFB8AA3B:f               {A@1}    //  ALU pipe: float; $58
        math.exp (32|M0)         r58.0<1>:f    acc2.0<1;1,0>:f                                       //  ALU pipe: math; $68
        add (32|M0)              acc2.0<1>:f   r48.0<1;1,0>:f    0x3F800000:f               {M@1}    //  ALU pipe: float; $51
        math.exp (32|M0)         r50.0<1>:f    acc0.0<1;1,0>:f                                       //  ALU pipe: math; $59
        mov (32|M0)              r45.0<1>:f    r17.1<2;1,0>:bf                                       //  ALU pipe: int; $76
        mov (32|M0)              r63.0<1>:f    r19.1<2;1,0>:bf                                       //  ALU pipe: int; $94
        mov (32|M0)              r55.0<1>:f    r19.0<2;1,0>:bf                                       //  ALU pipe: int; $85
        math.inv (32|M0)         r42.0<1>:f    acc2.0<1;1,0>:f                                       //  ALU pipe: math; $52
        mul (32|M0)              acc2.0<1>:f   r45.0<1;1,0>:f    0xBFB8AA3B:f               {A@1}    //  ALU pipe: float; $76
        mul (32|M0)              acc0.0<1>:f   r63.0<1;1,0>:f    0xBFB8AA3B:f               {I@2}    //  ALU pipe: float; $94
        mul (32|M0)              r60.0<1>:f    r55.0<1;1,0>:f    0xBFB8AA3B:f               {I@1}    //  ALU pipe: float; $85
        math.exp (32|M0)         r6.0<1>:f     acc2.0<1;1,0>:f                                       //  ALU pipe: math; $77
        mov (32|M0)              r11.0<1>:f    r21.0<2;1,0>:bf                                       //  ALU pipe: int; $103
        math.exp (32|M0)         r2.0<1>:f     acc0.0<1;1,0>:f                                       //  ALU pipe: math; $95
        add (32|M0)              acc0.0<1>:f   r50.0<1;1,0>:f    0x3F800000:f               {M@1}    //  ALU pipe: float; $60
        math.exp (32|M0)         r40.0<1>:f    r60.0<1;1,0>:f                   {F@2}                //  ALU pipe: math; $86
        mul (32|M0)              acc2.0<1>:f   r11.0<1;1,0>:f    0xBFB8AA3B:f               {I@1}    //  ALU pipe: float; $103
        math.inv (32|M0)         r8.0<1>:f     acc0.0<1;1,0>:f                                       //  ALU pipe: math; $61
        add (32|M0)              acc0.0<1>:f   r58.0<1;1,0>:f    0x3F800000:f               {M@1}    //  ALU pipe: float; $69
        mov (32|M0)              r51.0<1>:f    r21.1<2;1,0>:bf                  {F@3}                //  ALU pipe: int; $112
        math.exp (32|M0)         r18.0<1>:f    acc2.0<1;1,0>:f                                       //  ALU pipe: math; $104
        add (32|M0)              acc2.0<1>:f   r6.0<1;1,0>:f     0x3F800000:f               {Compacted,M@1} //  ALU pipe: float; $78
        math.inv (32|M0)         r38.0<1>:f    acc0.0<1;1,0>:f                                       //  ALU pipe: math; $70
        mul (32|M0)              acc0.0<1>:f   r51.0<1;1,0>:f    0xBFB8AA3B:f               {A@1}    //  ALU pipe: float; $112
        add (32|M0)              r48.0<1>:f    r40.0<1;1,0>:f    0x3F800000:f               {Compacted} //  ALU pipe: float; $87
        math.inv (32|M0)         r6.0<1>:f     acc2.0<1;1,0>:f                  {F@3}                //  ALU pipe: math; $79
        add (32|M0)              acc2.0<1>:f   r2.0<1;1,0>:f     0x3F800000:f               {Compacted,M@1} //  ALU pipe: float; $96
        math.exp (32|M0)         r58.0<1>:f    acc0.0<1;1,0>:f                                       //  ALU pipe: math; $113
        mul (32|M0)              acc0.0<1>:f   r31.0<1;1,0>:f    r42.0<1;1,0>:f   {Compacted,M@1}    //  ALU pipe: float; $53
        math.inv (32|M0)         r42.0<1>:f    r48.0<1;1,0>:f                   {F@1}                //  ALU pipe: math; $88
        mov (32|M0)              r16.0<1>:f    r23.0<2;1,0>:bf                  {$3.dst}             //  ALU pipe: int; $54
        add (32|M0)              r2.0<1>:f     r18.0<1;1,0>:f    0x3F800000:f               {Compacted} //  ALU pipe: float; $105
        math.inv (32|M0)         r18.0<1>:f    acc2.0<1;1,0>:f                  {F@1}                //  ALU pipe: math; $97
        mul (32|M0)              acc2.0<1>:f   r33.0<1;1,0>:f    r8.0<1;1,0>:f    {Compacted,M@1}    //  ALU pipe: float; $62
        mul (32|M0)              r74.0<1>:f    acc0.0<1;1,0>:f   r16.0<1;1,0>:f   {Compacted,I@1}    //  ALU pipe: float; $54
        mul (32|M0)              r9.0<1>:f     r35.0<1;1,0>:f    r38.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $71
        mov (32|M0)              r60.0<1>:f    r23.1<2;1,0>:bf                                       //  ALU pipe: int; $63
        add (32|M0)              r34.0<1>:f    r58.0<1;1,0>:f    0x3F800000:f               {Compacted} //  ALU pipe: float; $114
        math.inv (32|M0)         r40.0<1>:f    r2.0<1;1,0>:f                                         //  ALU pipe: math; $106
        mov (32|M0)              r20.0<1>:f    r25.0<2;1,0>:bf                                       //  ALU pipe: int; $72
        mul (32|M0)              r77.0<1>:f    acc2.0<1;1,0>:f   r60.0<1;1,0>:f   {Compacted,I@2}    //  ALU pipe: float; $63
        mul (32|M0)              r49.0<1>:f    r55.0<1;1,0>:f    r42.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $89
        mul (32|M0)              acc2.0<1>:f   r45.0<1;1,0>:f    r6.0<1;1,0>:f    {Compacted}        //  ALU pipe: float; $80
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   (abs)r74.0<1;1,0>:f  0x0:f            {F@6}           //  ALU pipe: float; $55
        mul (32|M0)              r81.0<1>:f    r9.0<1;1,0>:f     r20.0<1;1,0>:f   {A@1}              //  ALU pipe: float; $72
        math.inv (32|M0)         r54.0<1>:f    r34.0<1;1,0>:f                   {F@4}                //  ALU pipe: math; $115
        mov (32|M0)              r44.0<1>:f    r25.1<2;1,0>:bf                  {F@3}                //  ALU pipe: int; $81
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   (abs)r77.0<1;1,0>:f                 //  ALU pipe: float; $64
        mov (32|M0)              r56.0<1>:f    r27.0<2;1,0>:bf                                       //  ALU pipe: int; $90
        mul (32|M0)              r79.0<1>:f    acc2.0<1;1,0>:f   r44.0<1;1,0>:f   {Compacted,I@2}    //  ALU pipe: float; $81
        mul (32|M0)              acc2.0<1>:f   r63.0<1;1,0>:f    r18.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $98
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   (abs)r81.0<1;1,0>:f {F@4}           //  ALU pipe: float; $73
        mul (32|M0)              r85.0<1>:f    r49.0<1;1,0>:f    r56.0<1;1,0>:f   {Compacted,I@1}    //  ALU pipe: float; $90
        mov (32|M0)              r64.0<1>:f    r27.1<2;1,0>:bf                  {F@3}                //  ALU pipe: int; $99
        mul (32|M0)              r7.0<1>:f     r11.0<1;1,0>:f    r40.0<1;1,0>:f   {Compacted,M@2}    //  ALU pipe: float; $107
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   (abs)r79.0<1;1,0>:f                 //  ALU pipe: float; $82
        mul (32|M0)              r83.0<1>:f    acc2.0<1;1,0>:f   r64.0<1;1,0>:f   {Compacted,I@1}    //  ALU pipe: float; $99
        mov (32|M0)              r10.0<1>:f    r29.0<2;1,0>:bf                  {F@3}                //  ALU pipe: int; $108
        mul (32|M0)              acc2.0<1>:f   r51.0<1;1,0>:f    r54.0<1;1,0>:f   {Compacted,M@1}    //  ALU pipe: float; $116
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   (abs)r85.0<1;1,0>:f                 //  ALU pipe: float; $91
        mov (32|M0)              r18.0<1>:f    r29.1<2;1,0>:bf                                       //  ALU pipe: int; $117
        mul (32|M0)              r87.0<1>:f    r7.0<1;1,0>:f     r10.0<1;1,0>:f   {Compacted,I@2}    //  ALU pipe: float; $108
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   (abs)r83.0<1;1,0>:f {F@4}           //  ALU pipe: float; $100
        mul (32|M0)              r89.0<1>:f    acc2.0<1;1,0>:f   r18.0<1;1,0>:f   {Compacted,I@1}    //  ALU pipe: float; $117
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   (abs)r87.0<1;1,0>:f {F@3}           //  ALU pipe: float; $109
        sel (32|M0)   (ge)f0.0   r4.0<1>:f     acc0.0<1;1,0>:f   (abs)r89.0<1;1,0>:f {F@2}           //  ALU pipe: float; $118
(W)     mov (16|M0)              r25.0<1>:ud   r4.0<2;1,0>:ud                   {Compacted,F@1}      //  ALU pipe: int; $123
(W)     mov (16|M0)              r28.0<1>:ud   r4.1<2;1,0>:ud                   {Compacted}          //  ALU pipe: int; $123
(W)     sel (16|M0)   (ge)f0.0   r4.0<1>:f     r25.0<1;1,0>:f    r28.0<1;1,0>:f   {I@1}              //  ALU pipe: float; $123
(W)     mov (8|M0)               r29.0<1>:ud   r4.0<2;1,0>:ud                   {Compacted,F@1}      //  ALU pipe: int; $126
(W)     mov (8|M0)               r30.0<1>:ud   r4.1<2;1,0>:ud                   {Compacted}          //  ALU pipe: int; $126
(W)     sel (8|M0)    (ge)f0.0   r31.0<1>:f    r29.0<1;1,0>:f    r30.0<1;1,0>:f   {I@1}              //  ALU pipe: float; $126
        mov (32|M0)              r34.0<1>:ud   r31.0<1;4,0>:ud                  {F@1}                //  ALU pipe: int; $128
        mul (32|M0)              acc0.0<1>:f   r34.0<1;1,0>:f    0x3B124925:f               {I@1}    //  ALU pipe: float; $128
        sel (32|M0)   (ge)f0.0   r92.0<1>:f    acc0.0<1;1,0>:f   0x36924925:f                        //  ALU pipe: float; $129
        add (32|M0)              r38.0<1>:d    r92.0<1;1,0>:d    -8388608:d               {F@1}      //  ALU pipe: int; $130
        cmp (32|M0)   (lt)f0.0   null<1>:ud    r38.0<1;1,0>:ud   0x7E000001:ud              {I@1}    //  ALU pipe: int; $131
(f0.0)  goto (32|M0)                         _0_013            _0_013                                // $132
// B004: [inDivergent],  Preds:{B003},  Succs:{B006}
_0_014:
        cmp (32|M0)   (lt)f2.0   null<1>:ud    r92.0<1;1,0>:ud   0x800000:ud                         //  ALU pipe: int; $135
        mul (32|M0)              acc0.0<1>:f   r92.0<1;1,0>:f    0x5F800000:f                        //  ALU pipe: float; $134
(f2.0)  sel (32|M0)              r6.0<1>:f     acc0.0<1;1,0>:f   r92.0<1;1,0>:f                      //  ALU pipe: float; $136
        add (32|M0)              r8.0<1>:d     r6.0<1;1,0>:d     8388607:d               {F@1}       //  ALU pipe: int; $137
        shr (32|M0)              acc0.0<1>:ud  r8.0<1;1,0>:ud    23:w               {I@1}            //  ALU pipe: int; $138
        sel (32|M0)   (lt)f0.0   r12.0<1>:ud   acc0.0<1;1,0>:ud  0xFF:uw                             //  ALU pipe: int; $139
(W)     mov (1|M0)               r16.0<1>:f    0x1F800000:f                               {Compacted} //  ALU pipe: float; $141
        shl (32|M0)              r14.0<1>:d    r12.0<1;1,0>:d    23:w               {Compacted,I@1}  //  ALU pipe: int; $140
(f2.0)  sel (32|M0)              acc0.0<1>:f   r16.0<0;1,0>:f    0x3F800000:f               {F@1}    //  ALU pipe: float; $141
        mul (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   r14.0<1;1,0>:f   {I@1}              //  ALU pipe: float; $142
        math.inv (32|M0)         r94.0<1>:f    acc0.0<1;1,0>:f                                       //  ALU pipe: math; $143
        goto (32|M0)                         _0_013            _0_015                                // $144
// B005: [inDivergent],  Preds:{B003},  Succs:{B006}
_0_013:
        join (32|M0)                         _0_015                                                  // 
L1824:
        add (32|M0)              acc0.0<1>:d   r92.0<1;1,0>:d    8388607:d               {M@1}       //  ALU pipe: int; $146
        and (32|M0)              acc0.0<1>:d   acc0.0<1;1,0>:d   -8388608:d                          //  ALU pipe: int; $147
        add (32|M0)              r94.0<1>:d    -acc0.0<1;1,0>:d  2130706432:d                        //  ALU pipe: int; $148
// B006: Preds:{B005, B004},  Succs:{B007, B003}
_0_015:
        join (32|M0)                         L1888                                                   // 
L1888:
        mul (32|M0)              acc0.0<1>:f   r74.0<1;1,0>:f    r94.0<1;1,0>:f   {Compacted,I@2}    //  ALU pipe: float; $150
        sel (32|M0)   (lt)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0x43E00000:f                        //  ALU pipe: float; $151
        mul (32|M0)              acc2.0<1>:f   r77.0<1;1,0>:f    r94.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $159
        sel (32|M0)   (ge)f0.0   r7.0<1>:f     acc0.0<1;1,0>:f   0xC3E00000:f                        //  ALU pipe: float; $152
        mul (32|M0)              acc0.0<1>:f   r81.0<1;1,0>:f    r94.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $168
        mul (32|M0)              r54.0<1>:f    r79.0<1;1,0>:f    r94.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $177
        and (32|M0)   (eq)f3.0   null<1>:d     r7.0<1;1,0>:d     8191:w               {F@3}          //  ALU pipe: int; $153
        sel (32|M0)   (lt)f0.0   acc2.0<1>:f   acc2.0<1;1,0>:f   0x43E00000:f                        //  ALU pipe: float; $160
(W)     mov (1|M0)               r10.0<1>:hf   0x0:hf                                                //  ALU pipe: float; $155
        sel (32|M0)   (lt)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0x43E00000:f                        //  ALU pipe: float; $169
        sel (32|M0)   (lt)f0.0   r56.0<1>:f    r54.0<1;1,0>:f    0x43E00000:f               {F@4}    //  ALU pipe: float; $178
        sel (32|M0)   (ge)f0.0   r27.0<1>:f    acc2.0<1;1,0>:f   0xC3E00000:f                        //  ALU pipe: float; $161
(f3.0)  sel (32|M0)              r12.0<1>:d    r10.0<0;1,0>:w    8192:w               {F@4}          //  ALU pipe: int; $155
        sel (32|M0)   (ge)f0.0   r43.0<1>:f    acc0.0<1;1,0>:f   0xC3E00000:f                        //  ALU pipe: float; $170
        sel (32|M0)   (ge)f0.0   r59.0<1>:f    r56.0<1;1,0>:f    0xC3E00000:f               {F@3}    //  ALU pipe: float; $179
        and (32|M0)   (eq)f3.0   null<1>:d     r27.0<1;1,0>:d    8191:w               {F@3}          //  ALU pipe: int; $162
        and (32|M0)   (eq)f2.0   null<1>:d     r43.0<1;1,0>:d    8191:w               {F@2}          //  ALU pipe: int; $171
        and (32|M0)   (eq)f1.0   null<1>:d     r59.0<1;1,0>:d    8191:w               {F@1}          //  ALU pipe: int; $180
(f3.0)  sel (32|M0)              r30.0<1>:d    r10.0<0;1,0>:w    8192:w                              //  ALU pipe: int; $164
        bfn.(s0&s1|s2) (32|M0)   r14.0<1>:ud   r7.0<1;0>:ud      r67.1<0;0>:ud     r12.0<1>:ud      {I@5} //  ALU pipe: int; $156
(f2.0)  sel (32|M0)              r46.0<1>:d    r10.0<0;1,0>:w    8192:w                              //  ALU pipe: int; $173
(f1.0)  sel (32|M0)              r62.0<1>:d    r10.0<0;1,0>:w    8192:w                              //  ALU pipe: int; $182
        bfn.(s0&s1|s2) (32|M0)   r32.0<1>:ud   r27.0<1;0>:ud     r67.1<0;0>:ud     r30.0<1>:ud      {I@4} //  ALU pipe: int; $165
        mul (32|M0)              acc0.0<1>:f   r85.0<1;1,0>:f    r94.0<1;1,0>:f                      //  ALU pipe: float; $190
        mov (32|M0)              r16.0<2>:hf   r14.0<1;1,0>:f                   {I@4}                //  ALU pipe: int; $157
        bfn.(s0&s1|s2) (32|M0)   r48.0<1>:ud   r43.0<1;0>:ud     r67.1<0;0>:ud     r46.0<1>:ud      {I@4} //  ALU pipe: int; $174
        mul (32|M0)              r30.0<1>:f    r83.0<1;1,0>:f    r94.0<1;1,0>:f   {I@3}              //  ALU pipe: float; $199
        bfn.(s0&s1|s2) (32|M0)   r64.0<1>:ud   r59.0<1;0>:ud     r67.1<0;0>:ud     r62.0<1>:ud       //  ALU pipe: int; $183
        mov (32|M0)              r34.0<2>:hf   r32.0<1;1,0>:f                                        //  ALU pipe: int; $166
        mul (32|M0)              r46.0<1>:f    r87.0<1;1,0>:f    r94.0<1;1,0>:f   {I@3}              //  ALU pipe: float; $208
        mov (32|M0)              r18.0<1>:uw   r16.0<2;1,0>:uw                                       //  ALU pipe: int; $157
        sel (32|M0)   (lt)f0.0   r14.0<1>:f    acc0.0<1;1,0>:f   0x43E00000:f                        //  ALU pipe: float; $191
        mov (32|M0)              r50.0<2>:hf   r48.0<1;1,0>:f                                        //  ALU pipe: int; $175
        mul (32|M0)              acc2.0<1>:f   r89.0<1;1,0>:f    r94.0<1;1,0>:f                      //  ALU pipe: float; $217
        mov (32|M0)              r2.0<2>:hf    r64.0<1;1,0>:f                   {I@4}                //  ALU pipe: int; $184
        mov (32|M0)              r36.0<1>:uw   r34.0<2;1,0>:uw                  {I@4}                //  ALU pipe: int; $166
        sel (32|M0)   (lt)f0.0   acc0.0<1>:f   r30.0<1;1,0>:f    0x43E00000:f               {F@4}    //  ALU pipe: float; $200
(W)     mov (32|M0)              r19.0<1>:hf8  r18.0<1;1,0>:hf                  {I@4}                //  ALU pipe: int; $158
        mov (32|M0)              r52.0<1>:uw   r50.0<2;1,0>:uw                  {I@4}                //  ALU pipe: int; $175
        sel (32|M0)   (lt)f0.0   r48.0<1>:f    r46.0<1;1,0>:f    0x43E00000:f               {F@4}    //  ALU pipe: float; $209
        sel (32|M0)   (ge)f0.0   r17.0<1>:f    r14.0<1;1,0>:f    0xC3E00000:f               {A@2}    //  ALU pipe: float; $192
        mov (32|M0)              r4.0<1>:uw    r2.0<2;1,0>:uw                                        //  ALU pipe: int; $184
        sel (32|M0)   (lt)f0.0   acc2.0<1>:f   acc2.0<1;1,0>:f   0x43E00000:f                        //  ALU pipe: float; $218
(W)     mov (32|M0)              r19.32<1>:hf8  r36.0<1;1,0>:hf                                      //  ALU pipe: int; $167
        sel (32|M0)   (ge)f0.0   r35.0<1>:f    acc0.0<1;1,0>:f   0xC3E00000:f               {I@1}    //  ALU pipe: float; $201
        mov (32|M0)              r5.0<4>:b     r19.0<1;1,0>:b                                        //  ALU pipe: int; $186
(W)     mov (32|M0)              r20.0<1>:hf8  r52.0<1;1,0>:hf                                       //  ALU pipe: int; $176
        and (32|M0)   (eq)f0.0   null<1>:d     r17.0<1;1,0>:d    8191:w               {F@3}          //  ALU pipe: int; $193
        sel (32|M0)   (ge)f0.0   r51.0<1>:f    r48.0<1;1,0>:f    0xC3E00000:f               {I@2}    //  ALU pipe: float; $210
(W)     mov (32|M0)              r20.32<1>:hf8  r4.0<1;1,0>:hf                                       //  ALU pipe: int; $185
        and (32|M0)   (eq)f3.0   null<1>:d     r35.0<1;1,0>:d    8191:w               {F@2}          //  ALU pipe: int; $202
        mov (32|M0)              r5.1<4>:b     r19.32<1;1,0>:b                                       //  ALU pipe: int; $187
        sel (32|M0)   (ge)f0.0   r3.0<1>:f     acc2.0<1;1,0>:f   0xC3E00000:f               {I@3}    //  ALU pipe: float; $219
        and (32|M0)   (eq)f2.0   null<1>:d     r51.0<1;1,0>:d    8191:w               {F@2}          //  ALU pipe: int; $211
        mov (32|M0)              r5.2<4>:b     r20.0<1;1,0>:b                   {I@2}                //  ALU pipe: int; $188
        and (32|M0)   (eq)f1.0   null<1>:d     r3.0<1;1,0>:d     8191:w               {F@1}          //  ALU pipe: int; $220
        mov (32|M0)              r5.3<4>:b     r20.32<1;1,0>:b                  {I@2}                //  ALU pipe: int; $189
(f0.0)  sel (32|M0)              r20.0<1>:d    r10.0<0;1,0>:w    8192:w                              //  ALU pipe: int; $195
(f3.0)  sel (32|M0)              r38.0<1>:d    r10.0<0;1,0>:w    8192:w                              //  ALU pipe: int; $204
(f2.0)  sel (32|M0)              r54.0<1>:d    r10.0<0;1,0>:w    8192:w                              //  ALU pipe: int; $213
        bfn.(s0&s1|s2) (32|M0)   r22.0<1>:ud   r17.0<1;0>:ud     r67.1<0;0>:ud     r20.0<1>:ud      {I@3} //  ALU pipe: int; $196
(f1.0)  sel (32|M0)              r12.0<1>:d    r10.0<0;1,0>:w    8192:w                              //  ALU pipe: int; $222
        bfn.(s0&s1|s2) (32|M0)   r40.0<1>:ud   r35.0<1;0>:ud     r67.1<0;0>:ud     r38.0<1>:ud      {I@4} //  ALU pipe: int; $205 R{} IR{}{O:1,O:1,E:3,},  R{r67,} IR{}{E:2,O:3,},  {BC=1}
        bfn.(s0&s1|s2) (32|M0)   r56.0<1>:ud   r51.0<1;0>:ud     r67.1<0;0>:ud     r54.0<1>:ud      {I@4} //  ALU pipe: int; $214
        mov (32|M0)              r24.0<2>:hf   r22.0<1;1,0>:f                   {I@4}                //  ALU pipe: int; $197
        bfn.(s0&s1|s2) (32|M0)   r14.0<1>:ud   r3.0<1;0>:ud      r67.1<0;0>:ud     r12.0<1>:ud      {I@4} //  ALU pipe: int; $223 R{} IR{}{O:1,O:1,E:6,},  R{r67,} IR{}{E:2,O:6,},  {BC=1}
        mov (32|M0)              r42.0<2>:hf   r40.0<1;1,0>:f                   {I@4}                //  ALU pipe: int; $206
        mov (32|M0)              r58.0<2>:hf   r56.0<1;1,0>:f                   {I@4}                //  ALU pipe: int; $215
        mov (32|M0)              r26.0<1>:uw   r24.0<2;1,0>:uw                  {I@4}                //  ALU pipe: int; $197
        mov (32|M0)              r16.0<2>:hf   r14.0<1;1,0>:f                   {I@4}                //  ALU pipe: int; $224
        mov (32|M0)              r44.0<1>:uw   r42.0<2;1,0>:uw                  {I@4}                //  ALU pipe: int; $206
        mov (32|M0)              r60.0<1>:uw   r58.0<2;1,0>:uw                  {I@4}                //  ALU pipe: int; $215
(W)     mov (32|M0)              r27.0<1>:hf8  r26.0<1;1,0>:hf                  {I@4}                //  ALU pipe: int; $198
        mov (32|M0)              r18.0<1>:uw   r16.0<2;1,0>:uw                  {I@4}                //  ALU pipe: int; $224
(W)     mov (32|M0)              r27.32<1>:hf8  r44.0<1;1,0>:hf                 {I@4}                //  ALU pipe: int; $207
(W)     mov (32|M0)              r28.0<1>:hf8  r60.0<1;1,0>:hf                  {I@4}                //  ALU pipe: int; $216
        mov (32|M0)              r7.0<4>:b     r27.0<1;1,0>:b                   {I@4}                //  ALU pipe: int; $226
(W)     mov (32|M0)              r28.32<1>:hf8  r18.0<1;1,0>:hf                 {I@4}                //  ALU pipe: int; $225
        mov (32|M0)              r7.1<4>:b     r27.32<1;1,0>:b                  {I@2}                //  ALU pipe: int; $227
(W)     add (1|M0)               r67.0<1>:d    r67.0<0;1,0>:d    r68.1<0;1,0>:d                      //  ALU pipe: int; $232
        mov (32|M0)              r7.2<4>:b     r28.0<1;1,0>:b                   {I@2}                //  ALU pipe: int; $228
(W)     mov (1|M0)               s0.2<1>:q     r1.1<0;1,0>:q                                         //  ALU pipe: int; $231
        mad (32|M0)              r19.0<1>:d    r71.0<1;0>:d      r68.2<0;0>:d      96:w               //  ALU pipe: int; $230
        mov (32|M0)              r7.3<4>:b     r28.32<1;1,0>:b                  {I@3}                //  ALU pipe: int; $229
(W)     cmp (32|M0)   (lt)f0.0   null<1>:d     r67.0<0;1,0>:d    r68.0<0;1,0>:d                      //  ALU pipe: int; $233
        sendg.ugm (32|M0)        null     r19:2  r5:4  s0.16  0x100000005084 {I@2,$1} // rd:0 B; store.ugm.d32x2.a32s [s0.16+0x8*src0] // $231
(W&f0.0) jmpi                                _0_012                                                  // $234
// B007: Preds:{B006, B001},  Succs:{}
_0_010:
(W)     sendg.gtwy (1|M0)        null     r0:1  null:0  0x0 {EOT,$4} // rd:0 B; end of thread        // $236
L3264:
(W)     mov (16|M0)              null<1>:ud    0xC0599BB5:ud                                         // 
(W)     mov (16|M0)              null<1>:ud    0x2CC4E069:ud                                         // 
(W)     mov (16|M0)              null<1>:ud    0x0:ud                                                // 
(W)     mov (16|M0)              null<1>:ud    0x5E:ud                                               // 
//.BankConflicts: 2
//.ByteRMWs: 8
//
//.numALUInst: 215
//.accSubDef: 43
//.accSubUse: 43
//.accSubCandidateDef: 72
//.accSubCandidateUse: 72
//
//
//.singlePipeAtOneDistNum: 44
//.allAtOneDistNum: 6
//.syncInstCount: 0
//.tokenReuseCount: 0
//.AfterWriteTokenDepCount: 3
//.AfterReadTokenDepCount: 1
