//.kernel _ZN22__sycl_kernel_silu_opt19silu_mxfp8_moe_leanILi96ELi5ELb1ELi0EEEvPhS1_PKN4sycl3_V13ext6oneapi8bfloat16EiPKiii
//.platform XE3P_CRI
//.thread_config numGRF=96, numAcc=4, numSWSB=32
//.options_string "-emitCrossThreadOffR0Reloc -hashmovs 3227098037 751100009 -hashmovs1 0 91 "
//.instCount 318
//.RA type	GRAPH_COLORING_FF_RA
//.git-hash bd0ad0a5ffc33574f282d221aa21172f89134223
//.spill flag store 1
//.spill flag load 1
// .inputs
// +----------+----------+--------+----------+------------------+
// | id       | type     |  bytes | at       | from             |
// +----------+----------+--------+----------+------------------+
// | V0046    | :uq      |    0x8 | r1       | inline+0x0       |
// | V0034    | :uq      |    0x8 | r1+0x8   | inline+0x8       |
// | V0035    | :uq      |    0x8 | r1+0x10  | inline+0x10      |
// | V0036    | :uq      |    0x8 | r1+0x18  | inline+0x18      |
// | V0038    | :uq      |    0x8 | r1+0x20  | inline+0x20      |
// | V0037    | :d       |    0x4 | r1+0x28  | inline+0x28      |
// | V0039    | :d       |    0x4 | r1+0x2C  | inline+0x2C      |
// | V0040    | :d       |    0x4 | r1+0x30  | inline+0x30      |
// | V0044    | :d x 3   |    0xC | r1+0x34  | inline+0x34      |
// +----------+----------+--------+----------+------------------+
// B000: Preds:{},  Succs:{B001}
cross_thread_prolog:
(W)     mov (1|M0)               s0.3<1>:uq    0x0:uq                                                //  R_SYM_ADDR_32: __INTEL_PATCH_CROSS_THREAD_OFFSET_OFF_R0; ALU pipe: S0; 
// B001: Preds:{B000},  Succs:{B002, B012}
// _main_0:
(W)     mov (16|M0)              r54.0<1>:ud   r0.0<1;1,0>:ud                                        //  ALU pipe: int; $1
(W)     or (1|M0)                cr0.0<1>:ud   cr0.0<0;1,0>:ud   0x400004C0:ud              {A@1}    // $1
(W)     shl (1|M0)               r2.0<1>:q     r1.11<0;1,0>:d    2:w               {A@1}             //  ALU pipe: int; $4
(W)     mov (1|M0)               s0.2<1>:q     r1.4<0;1,0>:q                                         //  ALU pipe: int; $7
(W)     add (1|M0)               r55.3<1>:q    r2.0<0;1,0>:q     r1.4<0;1,0>:q    {I@2}              //  ALU pipe: int; $5
(W)     mov (1|M0)               r2.0<1>:d     r1.11<0;1,0>:d                                        //  ALU pipe: int; $6
(W)     mov (1|M0)               r55.0<1>:b    r54.8<0;1,0>:b                                        //  ALU pipe: int; $12
(W)     sendg.ugm (1|M0)         r2       r2:1  null:0  s0.16  0x100000005400 {A@2,$0} // rd:4 B; load.ugm.d32t.a32s [s0.16+0x4*src0] // $7
(W)     shl (1|M0)               r55.1<1>:d    r54.1<0;1,0>:d    3:w                                 //  ALU pipe: int; $11
(W)     mov (1|M0)               r55.0<1>:d    r55.0<0;1,0>:ub                  {I@2}                //  ALU pipe: int; $13
(W)     add (1|M0)               r55.3<1>:d    r55.1<0;1,0>:d    r55.0<0;1,0>:d   {I@1}              //  ALU pipe: int; $14
(W)     sel (1|M0)    (ge)f0.0   r2.0<1>:d     r2.0<0;1,0>:d     0:w               {Compacted,$0.dst} //  ALU pipe: int; $8
(W)     sel (1|M0)    (lt)f0.0   r2.0<1>:d     r2.0<0;1,0>:d     r1.10<0;1,0>:d   {Compacted,I@1}    //  ALU pipe: int; $9
(W)     mul (1|M0)               r55.5<1>:d    r2.0<0;1,0>:d     3:w               {I@1}             //  ALU pipe: int; $10
(W)     cmp (32|M0)   (lt)f0.0   null<1>:d     r55.3<0;1,0>:d    r55.5<0;1,0>:d   {I@1}              //  ALU pipe: int; $15
(W&~f0.0) jmpi                               _0_020                                                  // $16
// B002: Preds:{B001},  Succs:{B003}
_0_021:
(W)     mov (8|M0)               r2.0<1>:w     0x76543210:v                                          //  ALU pipe: int; $18
(W)     mov (1|M0)               s0.2<1>:q     r1.4<0;1,0>:q                                         //  ALU pipe: int; $26
(W)     add (8|M0)               r2.8<1>:w     r2.0<1;1,0>:w     8:w               {I@2}             //  ALU pipe: int; $19
(W)     add (1|M0)               r55.3<1>:q    r55.3<0;1,0>:q    4:w                                 //  ALU pipe: int; $21
(W)     add (16|M0)              r2.16<1>:w    r2.0<1;1,0>:w     16:w               {I@2}            //  ALU pipe: int; $20
        mov (32|M0)              r50.0<1>:d    r2.0<1;1,0>:uw                   {I@1}                //  ALU pipe: int; $23
        or (32|M0)               r64.0<1>:d    r50.0<1;1,0>:d    32:w               {Compacted,I@1}  //  ALU pipe: int; $27
        or (32|M0)               r62.0<1>:d    r50.0<1;1,0>:d    64:w               {Compacted}      //  ALU pipe: int; $30
        or (32|M0)               r60.0<1>:d    r50.0<1;1,0>:d    96:w               {Compacted}      //  ALU pipe: int; $33
        or (32|M0)               r58.0<1>:d    r50.0<1;1,0>:d    128:w               {Compacted}     //  ALU pipe: int; $36
        sel (32|M0)   (lt)f0.0   r2.0<1>:d     r50.0<1;1,0>:d    r1.11<0;1,0>:d                      //  ALU pipe: int; $25
        sel (32|M0)   (lt)f0.0   r4.0<1>:d     r64.0<1;1,0>:d    r1.11<0;1,0>:d   {I@5}              //  ALU pipe: int; $28
        sel (32|M0)   (lt)f0.0   r6.0<1>:d     r62.0<1;1,0>:d    r1.11<0;1,0>:d   {I@5}              //  ALU pipe: int; $31
        sel (32|M0)   (lt)f0.0   r8.0<1>:d     r60.0<1;1,0>:d    r1.11<0;1,0>:d   {I@5}              //  ALU pipe: int; $34
        sel (32|M0)   (lt)f0.0   r10.0<1>:d    r58.0<1;1,0>:d    r1.11<0;1,0>:d   {I@5}              //  ALU pipe: int; $37
        and (32|M0)   (eq)f0.0   null<1>:d     r50.0<1;1,0>:d    3:w                                 //  ALU pipe: int; $39
        sendg.ugm (32|M0)        r76      r2:2  null:0  s0.16  0x100000005000 {I@6,$1} // rd:128 B; load.ugm.d32.a32s [s0.16+0x4*src0] // $26
        sendg.ugm (32|M0)        r74      r4:2  null:0  s0.16  0x100000005000 {I@5,$2} // rd:128 B; load.ugm.d32.a32s [s0.16+0x4*src0] // $29
        sendg.ugm (32|M0)        r72      r6:2  null:0  s0.16  0x100000005000 {I@4,$3} // rd:128 B; load.ugm.d32.a32s [s0.16+0x4*src0] // $32
        sendg.ugm (32|M0)        r70      r8:2  null:0  s0.16  0x100000005000 {I@3,$4} // rd:128 B; load.ugm.d32.a32s [s0.16+0x4*src0] // $35
        sendg.ugm (32|M0)        r68      r10:2  null:0  s0.16  0x100000005000 {I@2,$5} // rd:128 B; load.ugm.d32.a32s [s0.16+0x4*src0] // $38
        shr (32|M0)              r66.0<1>:ud   r50.0<1;1,0>:ud   2:w                                 //  ALU pipe: int; $24
(W)     shr (1|M0)               r55.9<1>:ud   r1.13<0;1,0>:ud   5:w                                 //  ALU pipe: int; $22
(W)     mov (1|M0)               r55.1<1>:d    -8192:w                                               //  ALU pipe: int; $41
(W)     mov (1|M0)               r55.8<1>:ud   f0.0<0;1,0>:ud                                        //  ALU pipe: int; $39
// B003: Preds:{B011, B002},  Succs:{B004, B005}
_0_022:
(W)     mullh (1|M0)             r2.0<1>:d     r55.3<0;1,0>:d    1431655766:d               {$1.src} //  ALU pipe: int; $43
        sync.nop                             null                             {Compacted,$7.src}     // $50
(W)     mov (1|M0)               s0.2<1>:q     r1.3<0;1,0>:q                    {$5.src}             //  ALU pipe: int; $50
(W)     mov (1|M0)               r55.4<1>:d    r3.0<0;1,0>:d                    {Compacted,I@2}      //  ALU pipe: int; $43
(W)     mov (1|M0)               r55.4<1>:hf   0x1:hf                                                //  ALU pipe: float; $71
(W)     shr (1|M0)               r55.0<1>:ud   r55.4<0;1,0>:ud   31:w               {I@1}            //  ALU pipe: int; $44
(W)     mov (32|M0)              r52.0<1>:f    0xFF800000:f                                          //  ALU pipe: float; $162
(W)     add (1|M0)               r55.0<1>:d    r55.4<0;1,0>:d    r55.0<0;1,0>:d   {I@1}              //  ALU pipe: int; $45
(W)     mad (1|M0)               r55.4<1>:d    r55.3<0;0>:d      r55.0<0;0>:d      -3:w               {I@1} //  ALU pipe: int; $46
        cmp (32|M0)   (le)f3.0   null<1>:d     r76.0<1;1,0>:d    r55.0<0;1,0>:d   {$1.dst}           //  ALU pipe: int; $68
(W)     shl (1|M0)               r55.10<1>:d   r55.4<0;1,0>:d    5:w               {I@2}             //  ALU pipe: int; $47
(f3.0)  cmp (32|M0)   (ge)f3.0   null<1>:d     r1.11<0;1,0>:d    r50.0<1;1,0>:d                      //  ALU pipe: int; $69
        or (32|M0)               r48.0<1>:d    r55.10<0;1,0>:d   r50.0<1;1,0>:d   {I@2}              //  ALU pipe: int; $48
        mad (32|M0)              r18.0<1>:d    r48.0<1;0>:d      r55.0<0;0>:d      192:w               {I@1} //  ALU pipe: int; $49
        sendg.ugm (32|M0)        r10      r18:2  null:0  s0.16  0x100000005180 {I@1,$8} // rd:512 B; load.ugm.d32x4.a32s [s0.16+0x10*src0] // $50
        cmp (32|M0)   (le)f2.0   null<1>:d     r74.0<1;1,0>:d    r55.0<0;1,0>:d   {$2.dst}           //  ALU pipe: int; $72
        cmp (32|M0)   (le)f1.0   null<1>:d     r72.0<1;1,0>:d    r55.0<0;1,0>:d   {$3.dst}           //  ALU pipe: int; $76
        sendg.ugm (32|M0)        r2       r18:2  null:0  s0.16  0x100060005180 {$9} // rd:512 B; load.ugm.d32x4.a32s [s0.16+0x10*src0+0x600] // $59
(f3.0)  sel (32|M0)              acc0.0<1>:d   r55.4<0;1,0>:w    0:w               {F@2}             //  ALU pipe: int; $71
        cmp (32|M0)   (le)f0.0   null<1>:d     r70.0<1;1,0>:d    r55.0<0;1,0>:d   {$4.dst}           //  ALU pipe: int; $81
        cmp (32|M0)   (le)f3.0   null<1>:d     r68.0<1;1,0>:d    r55.0<0;1,0>:d   {$5.dst}           //  ALU pipe: int; $85
(f2.0)  cmp (32|M0)   (le)f2.0   null<1>:d     r64.0<1;1,0>:d    r1.11<0;1,0>:d                      //  ALU pipe: int; $73
(f1.0)  cmp (32|M0)   (le)f1.0   null<1>:d     r62.0<1;1,0>:d    r1.11<0;1,0>:d                      //  ALU pipe: int; $77
(f0.0)  cmp (32|M0)   (le)f0.0   null<1>:d     r60.0<1;1,0>:d    r1.11<0;1,0>:d                      //  ALU pipe: int; $82
(f3.0)  cmp (32|M0)   (le)f3.0   null<1>:d     r58.0<1;1,0>:d    r1.11<0;1,0>:d                      //  ALU pipe: int; $86
(f2.0)  sel (32|M0)              acc2.0<1>:d   r55.4<0;1,0>:w    0:w                                 //  ALU pipe: int; $75
(f1.0)  sel (32|M0)              r22.0<1>:d    r55.4<0;1,0>:w    0:w                                 //  ALU pipe: int; $79
        add3 (32|M0)             acc0.0<1>:d   acc0.0<1;0>:d     acc2.0<1;0>:d     r22.0<1>:d       {I@1} //  ALU pipe: int; $80
(f0.0)  sel (32|M0)              acc2.0<1>:d   r55.4<0;1,0>:w    0:w                                 //  ALU pipe: int; $84
(f3.0)  sel (32|M0)              r22.0<1>:d    r55.4<0;1,0>:w    0:w                                 //  ALU pipe: int; $88
        mov (32|M0)              r32.0<1>:f    r10.0<2;1,0>:bf                  {$8.dst}             //  ALU pipe: int; $92
        mov (32|M0)              r30.0<1>:f    r10.1<2;1,0>:bf                                       //  ALU pipe: int; $101
        add3 (32|M0)             r56.0<1>:d    acc0.0<1;0>:d     acc2.0<1;0>:d     r22.0<1>:d       {I@3} //  ALU pipe: int; $89
        mul (32|M0)              acc0.0<1>:f   r32.0<1;1,0>:f    0xBFB8AA3B:f               {I@1}    //  ALU pipe: float; $92
        mul (32|M0)              acc2.0<1>:f   r30.0<1;1,0>:f    0xBFB8AA3B:f                        //  ALU pipe: float; $101
        mov (32|M0)              r28.0<1>:f    r12.0<2;1,0>:bf                                       //  ALU pipe: int; $110
        math.exp (32|M0)         r36.0<1>:f    acc0.0<1;1,0>:f                                       //  ALU pipe: math; $93
        mul (32|M0)              acc0.0<1>:f   r28.0<1;1,0>:f    0xBFB8AA3B:f               {A@1}    //  ALU pipe: float; $110
        math.exp (32|M0)         r38.0<1>:f    acc2.0<1;1,0>:f                                       //  ALU pipe: math; $102
        mov (32|M0)              r26.0<1>:f    r12.1<2;1,0>:bf                                       //  ALU pipe: int; $119
        math.exp (32|M0)         r42.0<1>:f    acc0.0<1;1,0>:f                                       //  ALU pipe: math; $111
        mov (32|M0)              r24.0<1>:f    r14.0<2;1,0>:bf                                       //  ALU pipe: int; $128
        mul (32|M0)              acc0.0<1>:f   r26.0<1;1,0>:f    0xBFB8AA3B:f               {A@1}    //  ALU pipe: float; $119
        mov (32|M0)              r22.0<1>:f    r14.1<2;1,0>:bf                                       //  ALU pipe: int; $137
        mul (32|M0)              acc2.0<1>:f   r24.0<1;1,0>:f    0xBFB8AA3B:f               {I@2}    //  ALU pipe: float; $128
        add (32|M0)              r18.0<1>:f    r36.0<1;1,0>:f    0x3F800000:f               {$9.src} //  ALU pipe: float; $94
        math.exp (32|M0)         r40.0<1>:f    acc0.0<1;1,0>:f                                       //  ALU pipe: math; $120
        add (32|M0)              r44.0<1>:f    r38.0<1;1,0>:f    0x3F800000:f                        //  ALU pipe: float; $103
        mul (32|M0)              acc0.0<1>:f   r22.0<1;1,0>:f    0xBFB8AA3B:f               {A@1}    //  ALU pipe: float; $137
        math.exp (32|M0)         r38.0<1>:f    acc2.0<1;1,0>:f                  {F@2}                //  ALU pipe: math; $129
        mov (32|M0)              r20.0<1>:f    r16.0<2;1,0>:bf                                       //  ALU pipe: int; $146
        math.exp (32|M0)         r12.0<1>:f    acc0.0<1;1,0>:f                                       //  ALU pipe: math; $138
        mul (32|M0)              acc0.0<1>:f   r20.0<1;1,0>:f    0xBFB8AA3B:f               {A@1}    //  ALU pipe: float; $146
        add (32|M0)              r36.0<1>:f    r40.0<1;1,0>:f    0x3F800000:f                        //  ALU pipe: float; $121
        math.inv (32|M0)         r46.0<1>:f    r18.0<1;1,0>:f                                        //  ALU pipe: math; $95
        add (32|M0)              acc2.0<1>:f   r42.0<1;1,0>:f    0x3F800000:f                        //  ALU pipe: float; $112
        math.exp (32|M0)         r40.0<1>:f    acc0.0<1;1,0>:f                  {F@2}                //  ALU pipe: math; $147
        mov (32|M0)              r18.0<1>:f    r16.1<2;1,0>:bf                  {M@2}                //  ALU pipe: int; $155
        math.inv (32|M0)         r34.0<1>:f    acc2.0<1;1,0>:f                                       //  ALU pipe: math; $113
        mul (32|M0)              acc0.0<1>:f   r18.0<1;1,0>:f    0xBFB8AA3B:f               {A@1}    //  ALU pipe: float; $155
        math.inv (32|M0)         acc2.0<1>:f   r44.0<1;1,0>:f                                        //  ALU pipe: math; $104
        add (32|M0)              r10.0<1>:f    r38.0<1;1,0>:f    0x3F800000:f                        //  ALU pipe: float; $130
        math.exp (32|M0)         r38.0<1>:f    acc0.0<1;1,0>:f                  {F@1}                //  ALU pipe: math; $156
        mul (32|M0)              acc0.0<1>:f   r32.0<1;1,0>:f    r46.0<1;1,0>:f   {Compacted,M@1}    //  ALU pipe: float; $96
        add (32|M0)              r42.0<1>:f    r12.0<1;1,0>:f    0x3F800000:f               {Compacted} //  ALU pipe: float; $139
        math.inv (32|M0)         r32.0<1>:f    r36.0<1;1,0>:f                   {F@2}                //  ALU pipe: math; $122
        mul (32|M0)              r12.0<1>:f    r30.0<1;1,0>:f    acc2.0<1;1,0>:f                     //  ALU pipe: float; $105
        math.inv (32|M0)         r14.0<1>:f    r10.0<1;1,0>:f                                        //  ALU pipe: math; $131
        sync.nop                             null                             {Compacted,M@2}        // $97
        mov (32|M0)              r36.0<1>:f    r2.0<2;1,0>:bf                   {$9.dst}             //  ALU pipe: int; $97
        mul (32|M0)              r10.0<1>:f    acc0.0<1;1,0>:f   r36.0<1;1,0>:f   {Compacted,A@1}    //  ALU pipe: float; $97
        mov (32|M0)              r16.0<1>:f    r2.1<2;1,0>:bf                                        //  ALU pipe: int; $106
        mul (32|M0)              acc0.0<1>:f   r28.0<1;1,0>:f    r34.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $114
        add (32|M0)              acc2.0<1>:f   r40.0<1;1,0>:f    0x3F800000:f               {Compacted} //  ALU pipe: float; $148
        mul (32|M0)              r34.0<1>:f    r12.0<1;1,0>:f    r16.0<1;1,0>:f   {Compacted,A@1}    //  ALU pipe: float; $106
        add (32|M0)              r16.0<1>:f    r38.0<1;1,0>:f    0x3F800000:f               {Compacted} //  ALU pipe: float; $157
        mul (32|M0)              r38.0<1>:f    r26.0<1;1,0>:f    r32.0<1;1,0>:f                      //  ALU pipe: float; $123
        math.inv (32|M0)         r26.0<1>:f    acc2.0<1;1,0>:f                  {F@1}                //  ALU pipe: math; $149
        mov (32|M0)              r12.0<1>:f    r4.0<2;1,0>:bf                                        //  ALU pipe: int; $115
        mul (32|M0)              r30.0<1>:f    acc0.0<1;1,0>:f   r12.0<1;1,0>:f   {Compacted,I@1}    //  ALU pipe: float; $115
        math.inv (32|M0)         r28.0<1>:f    r42.0<1;1,0>:f                                        //  ALU pipe: math; $140
        mul (32|M0)              r36.0<1>:f    r24.0<1;1,0>:f    r14.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $132
        math.inv (32|M0)         r14.0<1>:f    r16.0<1;1,0>:f                   {F@1}                //  ALU pipe: math; $158
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   (abs)r10.0<1;1,0>:f  0x0:f                            //  ALU pipe: float; $98
        mov (32|M0)              r12.0<1>:f    r4.1<2;1,0>:bf                                        //  ALU pipe: int; $124
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   (abs)r34.0<1;1,0>:f                 //  ALU pipe: float; $107
        mul (32|M0)              r16.0<1>:f    r38.0<1;1,0>:f    r12.0<1;1,0>:f   {A@1}              //  ALU pipe: float; $124
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   (abs)r30.0<1;1,0>:f                 //  ALU pipe: float; $116
        mov (32|M0)              r12.0<1>:f    r6.0<2;1,0>:bf                   {F@2}                //  ALU pipe: int; $133
        mul (32|M0)              acc2.0<1>:f   r22.0<1;1,0>:f    r28.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $141
        mul (32|M0)              r22.0<1>:f    r36.0<1;1,0>:f    r12.0<1;1,0>:f   {Compacted,I@1}    //  ALU pipe: float; $133
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   (abs)r16.0<1;1,0>:f                 //  ALU pipe: float; $125
        mov (32|M0)              r12.0<1>:f    r6.1<2;1,0>:bf                   {F@2}                //  ALU pipe: int; $142
        mul (32|M0)              r24.0<1>:f    r20.0<1;1,0>:f    r26.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $150
        mul (32|M0)              r20.0<1>:f    acc2.0<1;1,0>:f   r12.0<1;1,0>:f   {Compacted,I@1}    //  ALU pipe: float; $142
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   (abs)r22.0<1;1,0>:f                 //  ALU pipe: float; $134
        mov (32|M0)              r12.0<1>:f    r8.0<2;1,0>:bf                   {F@2}                //  ALU pipe: int; $151
        mul (32|M0)              acc2.0<1>:f   r18.0<1;1,0>:f    r14.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $159
        mul (32|M0)              r14.0<1>:f    r24.0<1;1,0>:f    r12.0<1;1,0>:f   {Compacted,I@1}    //  ALU pipe: float; $151
        mov (32|M0)              r12.0<1>:f    r8.1<2;1,0>:bf                   {F@1}                //  ALU pipe: int; $160
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   (abs)r20.0<1;1,0>:f                 //  ALU pipe: float; $143
        mul (32|M0)              r6.0<1>:f     acc2.0<1;1,0>:f   r12.0<1;1,0>:f   {I@1}              //  ALU pipe: float; $160
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   (abs)r14.0<1;1,0>:f                 //  ALU pipe: float; $152
        sel (32|M0)   (ge)f0.0   r52.0<1>:f    acc0.0<1;1,0>:f   (abs)r6.0<1;1,0>:f {F@2}            //  ALU pipe: float; $161
(W)     mov (16|M0)              r3.0<1>:ud    r52.0<2;1,0>:ud                  {Compacted,F@1}      //  ALU pipe: int; $166
(W)     mov (16|M0)              r2.0<1>:ud    r52.1<2;1,0>:ud                  {Compacted}          //  ALU pipe: int; $166
(W)     sel (16|M0)   (ge)f0.0   r52.0<1>:f    r3.0<1;1,0>:f     r2.0<1;1,0>:f    {I@1}              //  ALU pipe: float; $166
(W)     mov (8|M0)               r3.0<1>:ud    r52.0<2;1,0>:ud                  {Compacted,F@1}      //  ALU pipe: int; $169
(W)     mov (8|M0)               r2.0<1>:ud    r52.1<2;1,0>:ud                  {Compacted}          //  ALU pipe: int; $169
(W)     sel (8|M0)    (ge)f0.0   r2.0<1>:f     r3.0<1;1,0>:f     r2.0<1;1,0>:f    {I@1}              //  ALU pipe: float; $169
        mov (32|M0)              r4.0<1>:ud    r2.0<1;4,0>:ud                   {F@1}                //  ALU pipe: int; $171
        mul (32|M0)              acc0.0<1>:f   r4.0<1;1,0>:f     0x3B124925:f               {I@1}    //  ALU pipe: float; $171
        sel (32|M0)   (ge)f0.0   r4.0<1>:f     acc0.0<1;1,0>:f   0x36924925:f                        //  ALU pipe: float; $172
        add (32|M0)              r2.0<1>:d     r4.0<1;1,0>:d     -8388608:d               {F@1}      //  ALU pipe: int; $173
        cmp (32|M0)   (lt)f3.0   null<1>:ud    r2.0<1;1,0>:ud    0x7E000001:ud              {I@1}    //  ALU pipe: int; $174
(f3.0)  goto (32|M0)                         _0_023            _0_023                                // $175
// B004: [inDivergent],  Preds:{B003},  Succs:{B006}
_0_024:
        cmp (32|M0)   (lt)f1.0   null<1>:ud    r4.0<1;1,0>:ud    0x800000:ud                         //  ALU pipe: int; $178
        mul (32|M0)              acc0.0<1>:f   r4.0<1;1,0>:f     0x5F800000:f                        //  ALU pipe: float; $177
(f1.0)  sel (32|M0)              r2.0<1>:f     acc0.0<1;1,0>:f   r4.0<1;1,0>:f    {I@3}              //  ALU pipe: float; $179
        add (32|M0)              r4.0<1>:d     r2.0<1;1,0>:d     8388607:d               {F@1}       //  ALU pipe: int; $180
        shr (32|M0)              acc0.0<1>:ud  r4.0<1;1,0>:ud    23:w               {I@1}            //  ALU pipe: int; $181
        sel (32|M0)   (lt)f0.0   r4.0<1>:ud    acc0.0<1;1,0>:ud  0xFF:uw                             //  ALU pipe: int; $182
(W)     mov (1|M0)               r55.2<1>:f    0x1F800000:f                               {Compacted} //  ALU pipe: float; $184
        shl (32|M0)              r2.0<1>:d     r4.0<1;1,0>:d     23:w               {Compacted,I@1}  //  ALU pipe: int; $183
(f1.0)  sel (32|M0)              acc0.0<1>:f   r55.2<0;1,0>:f    0x3F800000:f               {F@1}    //  ALU pipe: float; $184
        mul (32|M0)              r12.0<1>:f    acc0.0<1;1,0>:f   r2.0<1;1,0>:f    {I@1}              //  ALU pipe: float; $185
        math.inv (32|M0)         r8.0<1>:f     r12.0<1;1,0>:f                   {F@1}                //  ALU pipe: math; $186
        goto (32|M0)                         _0_023            _0_025                                // $187
// B005: [inDivergent],  Preds:{B003},  Succs:{B006}
_0_023:
        join (32|M0)                         _0_025                                                  // 
L2496:
        add (32|M0)              acc0.0<1>:d   r4.0<1;1,0>:d     8388607:d                           //  ALU pipe: int; $189
        and (32|M0)              r12.0<1>:d    acc0.0<1;1,0>:d   -8388608:d               {M@1}      //  ALU pipe: int; $190
        add (32|M0)              r8.0<1>:d     -r12.0<1;1,0>:d   2130706432:d               {I@1}    //  ALU pipe: int; $191
// B006: Preds:{B005, B004},  Succs:{B007, B011}
_0_025:
        join (32|M0)                         L2560                                                   // 
L2560:
        mul (32|M0)              acc0.0<1>:f   r10.0<1;1,0>:f    r8.0<1;1,0>:f    {I@2}              //  ALU pipe: float; $193
        sel (32|M0)   (lt)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0x43E00000:f                        //  ALU pipe: float; $194
        sel (32|M0)   (ge)f0.0   r2.0<1>:f     acc0.0<1;1,0>:f   0xC3E00000:f                        //  ALU pipe: float; $195
        and (32|M0)   (eq)f1.0   null<1>:d     r2.0<1;1,0>:d     8191:w               {F@1}          //  ALU pipe: int; $196
(W)     mov (1|M0)               r55.4<1>:hf   0x0:hf                                                //  ALU pipe: float; $198
(W)     mov (1|M0)               s0.2<1>:q     r1.1<0;1,0>:q                                         //  ALU pipe: int; $274
(f1.0)  sel (32|M0)              r10.0<1>:d    r55.4<0;1,0>:w    8192:w               {F@1}          //  ALU pipe: int; $198
        bfn.(s0&s1|s2) (32|M0)   r4.0<1>:ud    r2.0<1;0>:ud      r55.1<0;0>:ud     r10.0<1>:ud      {I@1} //  ALU pipe: int; $199
        mov (32|M0)              r2.0<2>:hf    r4.0<1;1,0>:f                    {I@1}                //  ALU pipe: int; $200
        mov (32|M0)              r4.0<1>:uw    r2.0<2;1,0>:uw                   {I@1}                //  ALU pipe: int; $200
        mul (32|M0)              acc0.0<1>:f   r34.0<1;1,0>:f    r8.0<1;1,0>:f                       //  ALU pipe: float; $202
(W)     mov (32|M0)              r10.0<1>:hf8  r4.0<1;1,0>:hf                   {I@1}                //  ALU pipe: int; $201
        sel (32|M0)   (lt)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0x43E00000:f                        //  ALU pipe: float; $203
        sel (32|M0)   (ge)f0.0   r2.0<1>:f     acc0.0<1;1,0>:f   0xC3E00000:f                        //  ALU pipe: float; $204
        and (32|M0)   (eq)f2.0   null<1>:d     r2.0<1;1,0>:d     8191:w               {F@1}          //  ALU pipe: int; $205
(f2.0)  sel (32|M0)              r18.0<1>:d    r55.4<0;1,0>:w    8192:w                              //  ALU pipe: int; $207
        bfn.(s0&s1|s2) (32|M0)   r4.0<1>:ud    r2.0<1;0>:ud      r55.1<0;0>:ud     r18.0<1>:ud      {I@1} //  ALU pipe: int; $208 R{} IR{}{E:1,O:3,E:1,},  R{r55,} IR{}{O:1,O:9,},  {BC=1}
        mov (32|M0)              r2.0<2>:hf    r4.0<1;1,0>:f                    {I@1}                //  ALU pipe: int; $209
        mov (32|M0)              r4.0<1>:uw    r2.0<2;1,0>:uw                   {I@1}                //  ALU pipe: int; $209
        mul (32|M0)              acc0.0<1>:f   r30.0<1;1,0>:f    r8.0<1;1,0>:f                       //  ALU pipe: float; $211
(W)     mov (32|M0)              r10.32<1>:hf8  r4.0<1;1,0>:hf                  {I@1}                //  ALU pipe: int; $210
        sel (32|M0)   (lt)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0x43E00000:f                        //  ALU pipe: float; $212
        sel (32|M0)   (ge)f0.0   r2.0<1>:f     acc0.0<1;1,0>:f   0xC3E00000:f                        //  ALU pipe: float; $213
        and (32|M0)   (eq)f1.0   null<1>:d     r2.0<1;1,0>:d     8191:w               {F@1}          //  ALU pipe: int; $214
(f1.0)  sel (32|M0)              r18.0<1>:d    r55.4<0;1,0>:w    8192:w                              //  ALU pipe: int; $216
        bfn.(s0&s1|s2) (32|M0)   r4.0<1>:ud    r2.0<1;0>:ud      r55.1<0;0>:ud     r18.0<1>:ud      {I@1} //  ALU pipe: int; $217 R{} IR{}{E:1,O:3,E:1,},  R{r55,} IR{}{O:1,O:9,},  {BC=1}
        mov (32|M0)              r2.0<2>:hf    r4.0<1;1,0>:f                    {I@1}                //  ALU pipe: int; $218
        mov (32|M0)              r4.0<1>:uw    r2.0<2;1,0>:uw                   {I@1}                //  ALU pipe: int; $218
        mul (32|M0)              acc0.0<1>:f   r16.0<1;1,0>:f    r8.0<1;1,0>:f                       //  ALU pipe: float; $220
(W)     mov (32|M0)              r11.0<1>:hf8  r4.0<1;1,0>:hf                   {I@1}                //  ALU pipe: int; $219
        sel (32|M0)   (lt)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0x43E00000:f                        //  ALU pipe: float; $221
        sel (32|M0)   (ge)f0.0   r2.0<1>:f     acc0.0<1;1,0>:f   0xC3E00000:f                        //  ALU pipe: float; $222
        and (32|M0)   (eq)f0.0   null<1>:d     r2.0<1;1,0>:d     8191:w               {F@1}          //  ALU pipe: int; $223
(f0.0)  sel (32|M0)              r16.0<1>:d    r55.4<0;1,0>:w    8192:w                              //  ALU pipe: int; $225
        bfn.(s0&s1|s2) (32|M0)   r4.0<1>:ud    r2.0<1;0>:ud      r55.1<0;0>:ud     r16.0<1>:ud      {I@1} //  ALU pipe: int; $226
        mov (32|M0)              r2.0<2>:hf    r4.0<1;1,0>:f                    {I@1}                //  ALU pipe: int; $227
        mov (32|M0)              r4.0<1>:uw    r2.0<2;1,0>:uw                   {I@1}                //  ALU pipe: int; $227
        mov (32|M0)              r2.0<4>:b     r10.0<1;1,0>:b                                        //  ALU pipe: int; $229
(W)     mov (32|M0)              r11.32<1>:hf8  r4.0<1;1,0>:hf                  {I@2}                //  ALU pipe: int; $228
        mov (32|M0)              r2.1<4>:b     r10.32<1;1,0>:b                  {I@2}                //  ALU pipe: int; $230
        mov (32|M0)              r2.2<4>:b     r11.0<1;1,0>:b                   {I@1}                //  ALU pipe: int; $231
        mov (32|M0)              r2.3<4>:b     r11.32<1;1,0>:b                  {I@1}                //  ALU pipe: int; $232
        mul (32|M0)              acc0.0<1>:f   r22.0<1;1,0>:f    r8.0<1;1,0>:f                       //  ALU pipe: float; $233
        sel (32|M0)   (lt)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0x43E00000:f                        //  ALU pipe: float; $234
        sel (32|M0)   (ge)f0.0   r10.0<1>:f    acc0.0<1;1,0>:f   0xC3E00000:f               {I@1}    //  ALU pipe: float; $235
        and (32|M0)   (eq)f3.0   null<1>:d     r10.0<1;1,0>:d    8191:w               {F@1}          //  ALU pipe: int; $236
(f3.0)  sel (32|M0)              r18.0<1>:d    r55.4<0;1,0>:w    8192:w                              //  ALU pipe: int; $238
        bfn.(s0&s1|s2) (32|M0)   r16.0<1>:ud   r10.0<1;0>:ud     r55.1<0;0>:ud     r18.0<1>:ud      {I@1} //  ALU pipe: int; $239
        mov (32|M0)              r10.0<2>:hf   r16.0<1;1,0>:f                   {I@1}                //  ALU pipe: int; $240
        mov (32|M0)              r16.0<1>:uw   r10.0<2;1,0>:uw                  {I@1}                //  ALU pipe: int; $240
(W)     mov (32|M0)              r22.0<1>:hf8  r16.0<1;1,0>:hf                  {I@1}                //  ALU pipe: int; $241
        mul (32|M0)              acc0.0<1>:f   r20.0<1;1,0>:f    r8.0<1;1,0>:f                       //  ALU pipe: float; $242
        sel (32|M0)   (lt)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0x43E00000:f                        //  ALU pipe: float; $243
        sel (32|M0)   (ge)f0.0   r18.0<1>:f    acc0.0<1;1,0>:f   0xC3E00000:f                        //  ALU pipe: float; $244
        and (32|M0)   (eq)f2.0   null<1>:d     r18.0<1;1,0>:d    8191:w               {F@1}          //  ALU pipe: int; $245
(f2.0)  sel (32|M0)              r16.0<1>:d    r55.4<0;1,0>:w    8192:w                              //  ALU pipe: int; $247
        bfn.(s0&s1|s2) (32|M0)   r10.0<1>:ud   r18.0<1;0>:ud     r55.1<0;0>:ud     r16.0<1>:ud      {I@1} //  ALU pipe: int; $248
        mov (32|M0)              r16.0<2>:hf   r10.0<1;1,0>:f                   {I@1}                //  ALU pipe: int; $249
        mov (32|M0)              r10.0<1>:uw   r16.0<2;1,0>:uw                  {I@1}                //  ALU pipe: int; $249
(W)     mov (32|M0)              r22.32<1>:hf8  r10.0<1;1,0>:hf                 {I@1}                //  ALU pipe: int; $250
        mul (32|M0)              acc0.0<1>:f   r14.0<1;1,0>:f    r8.0<1;1,0>:f                       //  ALU pipe: float; $251
        sel (32|M0)   (lt)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0x43E00000:f                        //  ALU pipe: float; $252
        sel (32|M0)   (ge)f0.0   r10.0<1>:f    acc0.0<1;1,0>:f   0xC3E00000:f               {I@1}    //  ALU pipe: float; $253
        and (32|M0)   (eq)f1.0   null<1>:d     r10.0<1;1,0>:d    8191:w               {F@1}          //  ALU pipe: int; $254
(f1.0)  sel (32|M0)              r16.0<1>:d    r55.4<0;1,0>:w    8192:w                              //  ALU pipe: int; $256
        bfn.(s0&s1|s2) (32|M0)   r14.0<1>:ud   r10.0<1;0>:ud     r55.1<0;0>:ud     r16.0<1>:ud      {I@1} //  ALU pipe: int; $257
        mov (32|M0)              r10.0<2>:hf   r14.0<1;1,0>:f                   {I@1}                //  ALU pipe: int; $258
        mov (32|M0)              r14.0<1>:uw   r10.0<2;1,0>:uw                  {I@1}                //  ALU pipe: int; $258
        mul (32|M0)              acc0.0<1>:f   r6.0<1;1,0>:f     r8.0<1;1,0>:f                       //  ALU pipe: float; $260
        sel (32|M0)   (lt)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0x43E00000:f                        //  ALU pipe: float; $261
        sel (32|M0)   (ge)f0.0   r8.0<1>:f     acc0.0<1;1,0>:f   0xC3E00000:f                        //  ALU pipe: float; $262
        and (32|M0)   (eq)f0.0   null<1>:d     r8.0<1;1,0>:d     8191:w               {F@1}          //  ALU pipe: int; $263
(f0.0)  sel (32|M0)              r6.0<1>:d     r55.4<0;1,0>:w    8192:w                              //  ALU pipe: int; $265
        bfn.(s0&s1|s2) (32|M0)   r10.0<1>:ud   r8.0<1;0>:ud      r55.1<0;0>:ud     r6.0<1>:ud       {I@1} //  ALU pipe: int; $266
        mov (32|M0)              r6.0<2>:hf    r10.0<1;1,0>:f                   {I@1}                //  ALU pipe: int; $267
        mov (32|M0)              r8.0<1>:uw    r6.0<2;1,0>:uw                   {I@1}                //  ALU pipe: int; $267
        mov (32|M0)              r4.0<4>:b     r22.0<1;1,0>:b                                        //  ALU pipe: int; $269
(W)     mov (32|M0)              r23.0<1>:hf8  r14.0<1;1,0>:hf                                       //  ALU pipe: int; $259
(W)     mov (32|M0)              r23.32<1>:hf8  r8.0<1;1,0>:hf                  {I@3}                //  ALU pipe: int; $268
        mov (32|M0)              r4.1<4>:b     r22.32<1;1,0>:b                  {I@3}                //  ALU pipe: int; $270
        mov (32|M0)              r4.2<4>:b     r23.0<1;1,0>:b                   {I@1}                //  ALU pipe: int; $271
        mad (32|M0)              r6.0<1>:d     r48.0<1;0>:d      r55.0<0;0>:d      96:w               //  ALU pipe: int; $273
        mov (32|M0)              r4.3<4>:b     r23.32<1;1,0>:b                  {I@2}                //  ALU pipe: int; $272
        sendg.ugm (32|M0)        null     r6:2  r2:4  s0.16  0x100000005084 {I@1,$10} // rd:0 B; store.ugm.d32x2.a32s [s0.16+0x8*src0] // $274
(W)     mov (32|M0)              r2.0<1>:d     0:w                               {$10.src}           //  ALU pipe: int; $275
        mov (32|M0)              r2.0<1>:f     r56.0<1;1,0>:f                   {Compacted,I@1}      //  ALU pipe: float; $276
(W)     add (16|M0)              r3.0<1>:d     r2.0<1;1,0>:d     r3.0<1;1,0>:d    {Compacted,F@1}    //  ALU pipe: int; $277
(W)     mov (8|M0)               r2.0<1>:d     r3.8<1;1,0>:d                    {Compacted,I@1}      //  ALU pipe: int; $278
(W)     mov (1|M0)               f3.0<1>:ud    r55.8<0;1,0>:ud                  {Compacted}          //  ALU pipe: int; $282
(W)     add (8|M0)               r3.0<1>:d     r3.0<1;1,0>:d     r2.0<1;1,0>:d    {Compacted,I@2}    //  ALU pipe: int; $278
(W)     mov (4|M0)               r2.0<1>:d     r3.4<1;1,0>:d                    {Compacted,I@1}      //  ALU pipe: int; $279
(W)     add (4|M0)               r3.0<1>:d     r3.0<1;1,0>:d     r2.0<1;1,0>:d    {Compacted,I@1}    //  ALU pipe: int; $279
(W)     mov (2|M0)               r2.0<1>:d     r3.2<1;1,0>:d                    {Compacted,I@1}      //  ALU pipe: int; $280
(W)     add (2|M0)               r2.0<1>:d     r3.0<1;1,0>:d     r2.0<1;1,0>:d    {Compacted,I@1}    //  ALU pipe: int; $280
(W)     add (1|M0)               r55.2<1>:d    r2.0<0;1,0>:d     r2.1<0;1,0>:d    {Compacted,I@1}    //  ALU pipe: int; $281
(~f3.0) goto (32|M0)                         _0_026            _0_026                                // $282
// B007: [inDivergent],  Preds:{B006},  Succs:{B008, B011}
_0_027:
(W)     add (1|M0)               r55.12<1>:d   r55.2<0;1,0>:d    -1:w               {I@2}            //  ALU pipe: int; $284
        shr (32|M0)              r4.0<1>:ud    r12.0<1;1,0>:ud   23:w                                //  ALU pipe: int; $301
(W)     shl (1|M0)               r55.5<1>:q    r55.12<0;1,0>:d   2:w               {I@2}             //  ALU pipe: int; $286
        mov (32|M0)              r6.0<4>:b     r4.0<1;1,0>:d                    {I@2}                //  ALU pipe: int; $302
(W)     mov (1|M0)               s0.2<1>:q     r1.4<0;1,0>:q                                         //  ALU pipe: int; $294
(W)     mov (1|M0)               r8.0<1>:d     r55.12<0;1,0>:d                  {Compacted}          //  ALU pipe: int; $287
(W)     add (1|M0)               r4.0<1>:q     r55.3<0;1,0>:q    r55.5<0;1,0>:q   {Compacted,I@4}    //  ALU pipe: int; $289
(W)     sendg.ugm (1|M0)         r9       r8:1  null:0  s0.16  0x100000005400 {I@2,$11} // rd:4 B; load.ugm.d32t.a32s [s0.16+0x4*src0] // $288
(W)     sendg.ugm (1|M0)         r10      r4:1  null:0  0x9480 {I@1,$12} // rd:8 B; load.ugm.d32x2t.a64 [src0] // $290
(W)     mov (1|M0)               r2.0<1>:d     r55.2<0;1,0>:d                                        //  ALU pipe: int; $293
(W)     shl (1|M0)               r55.2<1>:d    r55.4<0;1,0>:d    3:w                                 //  ALU pipe: int; $296
(W)     sendg.ugm (1|M0)         r11      r2:1  null:0  s0.16  0x100000005400 {I@2,$13} // rd:4 B; load.ugm.d32t.a32s [s0.16+0x4*src0] // $294
        or (32|M0)               acc0.0<1>:d   r55.2<0;1,0>:d    r66.0<1;1,0>:d   {I@1}              //  ALU pipe: int; $297
        mov (32|M0)              r8.0<1>:b     r6.0<4;1,0>:b                    {$11.src}            //  ALU pipe: int; $302
        mov (32|M0)              r4.0<1>:ud    r8.0<1;1,0>:ub                   {@1,$12.src}         //  ALU pipe: int; $303
(W)     mov (1|M0)               s0.3<1>:q     r1.2<0;1,0>:q                    {S@1}                //  ALU pipe: int; $304
(W)     not (1|M0)               r9.1<1>:d     r9.0<0;1,0>:d                    {$11.dst}            //  ALU pipe: int; $305
(W)     add (1|M0)               r10.2<1>:d    r55.0<0;1,0>:d    -r9.0<0;1,0>:d   {$12.dst}          //  ALU pipe: int; $292
(W)     add (1|M0)               r9.0<1>:d     r10.1<0;1,0>:d    -r10.0<0;1,0>:d                     //  ALU pipe: int; $291
(W)     mul (1|M0)               r10.3<1>:d    r10.0<0;1,0>:d    r1.12<0;1,0>:d                      //  ALU pipe: int; $295
        mul (32|M0)              acc0.0<1>:d   acc0.0<1;1,0>:d   r9.0<0;1,0>:d    {I@2}              //  ALU pipe: int; $298
(W)     add (1|M0)               r10.4<1>:d    r11.0<0;1,0>:d    r9.1<0;1,0>:d    {$13.dst}          //  ALU pipe: int; $306
        add3 (32|M0)             r8.0<1>:d     r10.3<0;0>:d      acc0.0<1;0>:d     r10.2<0>:d       {I@3} //  ALU pipe: int; $300
(W)     cmp (32|M0)   (eq)f0.0   null<1>:d     r10.2<0;1,0>:d    r10.4<0;1,0>:d   {I@2}              //  ALU pipe: int; $307
        sendg.ugm (32|M0)        null     r8:2  r4:2  s0.24  0x6004 {I@2,$6} // rd:0 B; store.ugm.d8u32.a32s [s0.24+src0] // $304
        add (32|M0)              r2.0<1>:d     r10.3<0;1,0>:d    acc0.0<1;1,0>:d                     //  ALU pipe: int; $299
(~f0.0) goto (32|M0)                         _0_026            _0_026                                // $308
// B008: [inDivergent],  Preds:{B007},  Succs:{B009, B011}
_0_028:
(W)     add3 (1|M0)              r10.0<1>:d    r10.1<0;0>:d      -r10.0<0;0>:d     -r10.2<0>:d       //  ALU pipe: int; $310
(W)     cmp (32|M0)   (gt)f3.0   null<1>:d     r10.0<0;1,0>:d    1:w               {I@1}             //  ALU pipe: int; $311
(~f3.0) goto (32|M0)                         _0_026            _0_026                                // $312
// B009: [inDivergent],  Preds:{B008},  Succs:{B010}
_0_029:
(W)     mov (1|M0)               r55.0<1>:d    1:w                               {Compacted}         //  ALU pipe: int; $314
// B010: [inDivergent],  Preds:{B010, B009},  Succs:{B011, B010}
_0_030:
        add3 (32|M0)             r6.0<1>:d     r2.0<1;0>:d       r10.2<0;0>:d      r55.0<0>:d       {@1,$7.src} //  ALU pipe: int; $316
(W)     add (1|M0)               r55.0<1>:d    r55.0<0;1,0>:d    1:w               {Compacted}       //  ALU pipe: int; $319
        mov (32|M0)              r4.0<1>:ud    0x0:uw                              {$6.src}          //  ALU pipe: int; $317
(W)     mov (1|M0)               s0.2<1>:q     r1.2<0;1,0>:q                                         //  ALU pipe: int; $318
(W)     cmp (32|M0)   (lt)f2.0   null<1>:d     r55.0<0;1,0>:d    r10.0<0;1,0>:d   {I@3}              //  ALU pipe: int; $320
        sendg.ugm (32|M0)        null     r6:2  r4:2  s0.16  0x6004 {I@2,$7} // rd:0 B; store.ugm.d8u32.a32s [s0.16+src0] // $318
(W&f2.0) jmpi                                _0_030                                                  // $321
// B011: Preds:{B010, B008, B007, B006},  Succs:{B012, B003}
_0_026:
        join (32|M0)                         L4608                                                   // 
L4608:
(W)     add (1|M0)               r55.3<1>:d    r55.3<0;1,0>:d    r55.9<0;1,0>:d                      //  ALU pipe: int; $323
(W)     cmp (32|M0)   (lt)f1.0   null<1>:d     r55.3<0;1,0>:d    r55.5<0;1,0>:d   {I@1}              //  ALU pipe: int; $324
(W&f1.0) jmpi                                _0_022                                                  // $325
// B012: Preds:{B011, B001},  Succs:{}
_0_020:
(W)     sendg.gtwy (1|M0)        null     r0:1  null:0  0x0 {EOT,$14} // rd:0 B; end of thread       // $327
L4672:
(W)     mov (16|M0)              null<1>:ud    0xC0599BB5:ud                                         // 
(W)     mov (16|M0)              null<1>:ud    0x2CC4E069:ud                                         // 
(W)     mov (16|M0)              null<1>:ud    0x0:ud                                                // 
(W)     mov (16|M0)              null<1>:ud    0x5B:ud                                               // 
//.BankConflicts: 2
//.ByteRMWs: 9
//
//.numALUInst: 292
//.accSubDef: 49
//.accSubUse: 50
//.accSubCandidateDef: 74
//.accSubCandidateUse: 75
//
//
//.singlePipeAtOneDistNum: 98
//.allAtOneDistNum: 10
//.syncInstCount: 2
//.tokenReuseCount: 0
//.AfterWriteTokenDepCount: 11
//.AfterReadTokenDepCount: 9
