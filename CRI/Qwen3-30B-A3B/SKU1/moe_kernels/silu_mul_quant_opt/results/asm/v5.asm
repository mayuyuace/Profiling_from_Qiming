//.kernel _ZN22__sycl_kernel_silu_opt18silu_mxfp8_moe_optILi1ELb1ELi1ELb0ELb0ELi0ELi0EEEvPhS1_PKN4sycl3_V13ext6oneapi8bfloat16EiiPKiiiSA_
//.platform XE3P_CRI
//.thread_config numGRF=96, numAcc=4, numSWSB=32
//.options_string "-emitCrossThreadOffR0Reloc -hashmovs 3227098037 751100009 -hashmovs1 0 49 "
//.instCount 482
//.RA type	GRAPH_COLORING_RR_BC_RA
//.git-hash bd0ad0a5ffc33574f282d221aa21172f89134223
// .inputs
// +----------+----------+--------+----------+------------------+
// | id       | type     |  bytes | at       | from             |
// +----------+----------+--------+----------+------------------+
// | V0047    | :uq      |    0x8 | r1       | inline+0x0       |
// | V0048    | :uq      |    0x8 | r1+0x8   | inline+0x8       |
// | V0034    | :uq      |    0x8 | r1+0x10  | inline+0x10      |
// | V0035    | :uq      |    0x8 | r1+0x18  | inline+0x18      |
// | V0036    | :uq      |    0x8 | r1+0x20  | inline+0x20      |
// | V0039    | :uq      |    0x8 | r1+0x28  | inline+0x28      |
// | V0451    | :uq      |    0x8 | r1+0x30  | inline+0x30      |
// | V0037    | :d       |    0x4 | r1+0x38  | inline+0x38      |
// | V0038    | :d       |    0x4 | r1+0x3C  | inline+0x3C      |
// | V0040    | :d       |    0x4 | r2       | cti+0x0          |
// | V0041    | :d       |    0x4 | r2+0x4   | cti+0x4          |
// | V0045    | :d x 3   |    0xC | r2+0x8   | cti+0x8          |
// +----------+----------+--------+----------+------------------+
// B000: Preds:{},  Succs:{B001}
cross_thread_prolog:
(W)     mov (1|M0)               s0.3<1>:uq    0x0:uq                                                //  R_SYM_ADDR_32: __INTEL_PATCH_CROSS_THREAD_OFFSET_OFF_R0; ALU pipe: S0; 
(W)     sendg.ugm (1|M0)         r2       r1:1  null:0  s0.24  0x289600 {A@1,$0} // rd:32 B; load.ugm.d32x8t.a64.ovf.ca.ca.uc [s0.24+src0] // 
// B001: Preds:{B000},  Succs:{B002, B023}
// _main_0:
(W)     mov (16|M0)              r84.0<1>:ud   r0.0<1;1,0>:ud                   {Compacted}          //  ALU pipe: int; $1
(W)     or (1|M0)                cr0.0<1>:ud   cr0.0<0;1,0>:ud   0x400004C0:ud              {A@1}    // $1
(W)     mov (1|M0)               r3.0<1>:f     r2.0<0;1,0>:f                    {Compacted,A@1,$0.dst} //  ALU pipe: float; $6
(W)     mov (1|M0)               s0.2<1>:q     r1.5<0;1,0>:q                                         //  ALU pipe: int; $7
(W)     shl (1|M0)               r2.3<1>:q     r2.0<0;1,0>:d     2:w                                 //  ALU pipe: int; $4
(W)     sendg.ugm (1|M0)         r3       r3:1  null:0  s0.16  0x100000005400 {A@1,$1} // rd:4 B; load.ugm.d32t.a32s [s0.16+0x4*src0] // $7
(W)     add (1|M0)               r2.4<1>:q     r2.3<0;1,0>:q     r1.5<0;1,0>:q    {I@1}              //  ALU pipe: int; $5
(W)     shl (1|M0)               r2.6<1>:d     r84.1<0;1,0>:d    8:w                                 //  ALU pipe: int; $12
(W)     sel (1|M0)    (ge)f0.0   r2.5<1>:d     r3.0<0;1,0>:d     0:w               {$1.dst}          //  ALU pipe: int; $8
(W)     sel (1|M0)    (lt)f0.0   r2.5<1>:d     r2.5<0;1,0>:d     r1.15<0;1,0>:d   {I@1}              //  ALU pipe: int; $9
(W)     mul (1|M0)               r2.13<1>:d    r2.5<0;1,0>:d     r1.14<0;1,0>:d   {I@1}              //  ALU pipe: int; $10
(W)     mov (1|M0)               r2.20<1>:b    r84.8<0;1,0>:b                                        //  ALU pipe: int; $11
(W)     mov (1|M0)               r2.5<1>:d     r2.20<0;1,0>:ub                  {I@1}                //  ALU pipe: int; $13
(W)     shl (1|M0)               r2.5<1>:d     r2.5<0;1,0>:d     5:w               {I@1}             //  ALU pipe: int; $14
(W)     add (1|M0)               r2.6<1>:d     r2.6<0;1,0>:d     r2.5<0;1,0>:d    {I@1}              //  ALU pipe: int; $15
(W)     cmp (32|M0)   (lt)f0.0   null<1>:d     r2.6<0;1,0>:d     r2.13<0;1,0>:d   {I@1}              //  ALU pipe: int; $16
(W&~f0.0) jmpi                               _0_032                                                  // $17
// B002: Preds:{B001},  Succs:{B003}
_0_033:
(W)     mov (8|M0)               r27.0<1>:w    0x76543210:v                                          //  ALU pipe: int; $19
(W)     add (1|M0)               r2.5<1>:q     r2.4<0;1,0>:q     4:w                                 //  ALU pipe: int; $22
(W)     add (8|M0)               r27.8<1>:w    r27.0<1;1,0>:w    8:w               {I@2}             //  ALU pipe: int; $20
(W)     asr (1|M0)               r2.8<1>:d     r1.14<0;1,0>:d    31:w                                //  ALU pipe: int; $26
(W)     add (16|M0)              r27.16<1>:w   r27.0<1;1,0>:w    16:w               {I@2}            //  ALU pipe: int; $21
        mov (32|M0)              r85.0<1>:d    r27.0<1;1,0>:uw                  {I@1}                //  ALU pipe: int; $23
(W)     cmp (32|M0)   (eq)f0.0   null<1>:d     r1.14<0;1,0>:d    0:w                                 //  ALU pipe: int; $25
        cmp (32|M0)   (lt)f1.0   null<1>:d     r2.0<0;1,0>:d     r85.0<1;1,0>:d   {I@2}              //  ALU pipe: int; $24
(W)     add (1|M0)               r2.5<1>:d     r2.8<0;1,0>:d     r1.14<0;1,0>:d                      //  ALU pipe: int; $27
(W)     xor (1|M0)               r2.7<1>:d     r2.5<0;1,0>:d     r2.8<0;1,0>:d    {I@1}              //  ALU pipe: int; $28
// B003: Preds:{B022, B002},  Succs:{B004, B005}
_0_034:
        sync.nop                             null                             {Compacted,$2.src}     // $30
        add (32|M0)              r37.0<1>:d    r2.6<0;1,0>:d     r85.0<1;1,0>:d   {Compacted,$3.src} //  ALU pipe: int; $30
(W&~f0.0) jmpi                               _0_035                                                  // $31
// B004: Preds:{B003},  Succs:{B006}
_0_036:
        mov (32|M0)              r58.0<1>:d    -1:w                               {Compacted}        //  ALU pipe: int; $33
(W)     jmpi                                 _0_037                                                  // $34
// B005: Preds:{B003},  Succs:{B006}
_0_035:
        asr (32|M0)              r68.0<1>:d    r37.0<1;1,0>:d    31:w               {Compacted,I@4}  //  ALU pipe: int; $36
        add3 (32|M0)             acc0.0<1>:d   r68.0<1;0>:d      r2.6<0;0>:d       r85.0<1>:d       {I@1} //  ALU pipe: int; $37
        xor (32|M0)              r71.0<1>:d    acc0.0<1;1,0>:d   r68.0<1;1,0>:d                      //  ALU pipe: int; $38
(W)     xor (1|M0)               cr0.0<1>:ud   cr0.0<0;1,0>:ud   0x30:uw              {A@1}          // $39
(W)     mov (1|M0)               r2.9<1>:f     r2.7<0;1,0>:ud                   {A@1}                //  ALU pipe: int; $40
        mov (32|M0)              r78.0<1>:f    r71.0<1;1,0>:ud                  {I@3}                //  ALU pipe: int; $43
(W)     mov (1|M0)               r2.5<1>:ud    r2.9<0;1,0>:f                    {I@2}                //  ALU pipe: int; $41
(W)     math.inv (1|M0)          r2.12<1>:f    r2.9<0;1,0>:f                                         //  ALU pipe: math; $44
(W)     add (1|M0)               r2.14<1>:d    r2.7<0;1,0>:d     -r2.5<0;1,0>:d   {I@1}              //  ALU pipe: int; $42
(W)     mov (1|M0)               r2.5<1>:f     0xB4C00000:f                               {I@1}      //  ALU pipe: float; $45
        mov (32|M0)              r92.0<1>:ud   r78.0<1;1,0>:f                                        //  ALU pipe: int; $47
(W)     mad (1|M0)               r2.5<1>:f     r2.12<0;0>:f      r2.5<0;0>:f       r2.12<0>:f       {A@1} //  ALU pipe: float; $45
        add (32|M0)              r22.0<1>:d    r71.0<1;1,0>:d    -r92.0<1;1,0>:d  {Compacted,I@1}    //  ALU pipe: int; $48
        mul (32|M0)              r94.0<1>:f    r78.0<1;1,0>:f    r2.5<0;1,0>:f    {Compacted,F@1}    //  ALU pipe: float; $46
        mov (32|M0)              r56.0<1>:ud   r94.0<1;1,0>:f                   {F@1}                //  ALU pipe: int; $49
(W)     mov (1|M0)               r2.12<1>:f    r2.14<0;1,0>:ud                                       //  ALU pipe: int; $50
        mov (32|M0)              r88.0<1>:f    r22.0<1;1,0>:ud                  {I@3}                //  ALU pipe: int; $51
        mov (32|M0)              r33.0<1>:f    r56.0<1;1,0>:ud                  {I@3}                //  ALU pipe: int; $52
        mad (32|M0)              acc0.0<1>:f   r78.0<1;0>:f      r33.0<1;0>:f      -r2.9<0>:f       {I@1} //  ALU pipe: float; $54
        mad (32|M0)              acc2.0<1>:f   r88.0<1;0>:f      r33.0<1;0>:f      -r2.12<0>:f       //  ALU pipe: float; $56
        add (32|M0)              acc0.0<1>:f   acc0.0<1;1,0>:f   acc2.0<1;1,0>:f                     //  ALU pipe: float; $57
        mul (32|M0)              r90.0<1>:f    r2.5<0;1,0>:f     acc0.0<1;1,0>:f                     //  ALU pipe: float; $58
(W)     xor (1|M0)               cr0.0<1>:ud   cr0.0<0;1,0>:ud   0x30:uw              {A@1}          // $59
        mov (32|M0)              r78.0<1>:ud   r90.0<1;1,0>:f                   {A@1}                //  ALU pipe: int; $60
        add (32|M0)              r30.0<1>:d    r78.0<1;1,0>:d    r56.0<1;1,0>:d   {I@1}              //  ALU pipe: int; $61
        mad (32|M0)              r76.0<1>:d    r71.0<1;0>:d      r30.0<1;0>:d      -r2.7<0>:d       {I@1} //  ALU pipe: int; $63
        cmp (32|M0)   (ge)f3.0   r74.0<1>:ud   r76.0<1;1,0>:ud   r2.7<0;1,0>:ud   {I@1}              //  ALU pipe: int; $64
        xor (32|M0)              acc0.0<1>:d   r68.0<1;1,0>:d    r2.8<0;1,0>:d                       //  ALU pipe: int; $62
        add3 (32|M0)             r71.0<1>:d    r30.0<1;0>:d      acc0.0<1;0>:d     -r74.0<1>:d      {I@2} //  ALU pipe: int; $65
        bfn.(s0^s1^s2) (32|M0)   r58.0<1>:ud   r71.0<1;0>:ud     r2.8<0;0>:ud      r68.0<1>:ud      {I@1} //  ALU pipe: int; $66
// B006: Preds:{B005, B004},  Succs:{B007, B008}
_0_037:
        shl (32|M0)              acc0.0<1>:d   r58.0<1;1,0>:d    1:w               {Compacted,I@1}   //  ALU pipe: int; $70
        mul (32|M0)              r28.0<1>:d    r58.0<1;1,0>:d    r1.14<0;1,0>:d   {Compacted}        //  ALU pipe: int; $68
        mul (32|M0)              acc0.0<1>:d   acc0.0<1;1,0>:d   r1.14<0;1,0>:d                      //  ALU pipe: int; $71
        add3 (32|M0)             r12.0<1>:d    acc0.0<1;0>:d     r37.0<1;0>:d      -r28.0<1>:d      {I@2} //  ALU pipe: int; $72
(W)     mov (1|M0)               s0.2<1>:q     r1.4<0;1,0>:q                                         //  ALU pipe: int; $73
        add3 (32|M0)             acc2.0<1>:d   r2.6<0;0>:d       r85.0<1;0>:d      -r28.0<1>:d       //  ALU pipe: int; $69
        sendg.ugm (32|M0)        r4       r12:2  null:0  s0.16  0x100000005180 {I@2,$5} // rd:512 B; load.ugm.d32x4.a32s [s0.16+0x10*src0] // $73
        add3 (32|M0)             r20.0<1>:d    acc0.0<1;0>:d     acc2.0<1;0>:d     r1.14<0>:d        //  ALU pipe: int; $82
        sendg.ugm (32|M0)        r12      r20:2  null:0  s0.16  0x100000005180 {I@1,$6} // rd:512 B; load.ugm.d32x4.a32s [s0.16+0x10*src0] // $83
(W)     mov (32|M0)              r70.0<1>:f    0xFF800000:f                                          //  ALU pipe: float; $164
        mov (32|M0)              r52.0<1>:f    r4.0<2;1,0>:bf                   {$5.dst}             //  ALU pipe: int; $94
        mul (32|M0)              acc0.0<1>:f   r52.0<1;1,0>:f    0xBFB8AA3B:f               {I@1}    //  ALU pipe: float; $94
        math.exp (32|M0)         r66.0<1>:f    acc0.0<1;1,0>:f                                       //  ALU pipe: math; $95
        mov (32|M0)              r50.0<1>:f    r4.1<2;1,0>:bf                                        //  ALU pipe: int; $103
        mov (32|M0)              r46.0<1>:f    r6.1<2;1,0>:bf                                        //  ALU pipe: int; $121
        mov (32|M0)              r48.0<1>:f    r6.0<2;1,0>:bf                                        //  ALU pipe: int; $112
        mul (32|M0)              acc2.0<1>:f   r50.0<1;1,0>:f    0xBFB8AA3B:f               {I@3}    //  ALU pipe: float; $103
        mul (32|M0)              acc0.0<1>:f   r46.0<1;1,0>:f    0xBFB8AA3B:f               {A@1}    //  ALU pipe: float; $121
        mul (32|M0)              r28.0<1>:f    r48.0<1;1,0>:f    0xBFB8AA3B:f               {I@1}    //  ALU pipe: float; $112
        add (32|M0)              r58.0<1>:f    r66.0<1;1,0>:f    0x3F800000:f                        //  ALU pipe: float; $96
        math.exp (32|M0)         r56.0<1>:f    acc2.0<1;1,0>:f                                       //  ALU pipe: math; $104
        mov (32|M0)              r44.0<1>:f    r8.0<2;1,0>:bf                                        //  ALU pipe: int; $130
        math.exp (32|M0)         r66.0<1>:f    acc0.0<1;1,0>:f                  {F@1}                //  ALU pipe: math; $122
        mov (32|M0)              r42.0<1>:f    r8.1<2;1,0>:bf                   {$4.src}             //  ALU pipe: int; $139
        math.exp (32|M0)         r22.0<1>:f    r28.0<1;1,0>:f                                        //  ALU pipe: math; $113
        mov (32|M0)              r60.0<1>:f    r10.0<2;1,0>:bf                                       //  ALU pipe: int; $148
        mul (32|M0)              acc2.0<1>:f   r44.0<1;1,0>:f    0xBFB8AA3B:f               {A@3}    //  ALU pipe: float; $130
        math.inv (32|M0)         r64.0<1>:f    r58.0<1;1,0>:f                                        //  ALU pipe: math; $97
        mul (32|M0)              acc0.0<1>:f   r42.0<1;1,0>:f    0xBFB8AA3B:f               {A@2}    //  ALU pipe: float; $139
        mul (32|M0)              r94.0<1>:f    r60.0<1;1,0>:f    0xBFB8AA3B:f               {I@1}    //  ALU pipe: float; $148
        add (32|M0)              r20.0<1>:f    r56.0<1;1,0>:f    0x3F800000:f               {$6.src} //  ALU pipe: float; $105
        math.exp (32|M0)         r40.0<1>:f    acc2.0<1;1,0>:f                                       //  ALU pipe: math; $131
        mov (32|M0)              r68.0<1>:f    r10.1<2;1,0>:bf                                       //  ALU pipe: int; $157
        math.exp (32|M0)         r56.0<1>:f    acc0.0<1;1,0>:f                  {F@1}                //  ALU pipe: math; $140
        add (32|M0)              acc0.0<1>:f   r22.0<1;1,0>:f    0x3F800000:f               {Compacted,M@1} //  ALU pipe: float; $114
        math.exp (32|M0)         r58.0<1>:f    r94.0<1;1,0>:f                                        //  ALU pipe: math; $149
        add (32|M0)              acc2.0<1>:f   r66.0<1;1,0>:f    0x3F800000:f               {Compacted} //  ALU pipe: float; $123
        math.inv (32|M0)         r72.0<1>:f    r20.0<1;1,0>:f                                        //  ALU pipe: math; $106
        mul (32|M0)              r54.0<1>:f    r68.0<1;1,0>:f    0xBFB8AA3B:f               {I@1}    //  ALU pipe: float; $157
        math.inv (32|M0)         r62.0<1>:f    acc0.0<1;1,0>:f                                       //  ALU pipe: math; $115
        add (32|M0)              acc0.0<1>:f   r40.0<1;1,0>:f    0x3F800000:f               {Compacted,M@1} //  ALU pipe: float; $132
        math.inv (32|M0)         r88.0<1>:f    acc2.0<1;1,0>:f                                       //  ALU pipe: math; $124
        mul (32|M0)              acc2.0<1>:f   r52.0<1;1,0>:f    r64.0<1;1,0>:f   {Compacted,M@1}    //  ALU pipe: float; $98
        math.exp (32|M0)         r4.0<1>:f     r54.0<1;1,0>:f                   {F@3}                //  ALU pipe: math; $158
        add (32|M0)              r26.0<1>:f    r56.0<1;1,0>:f    0x3F800000:f               {Compacted} //  ALU pipe: float; $141
        add (32|M0)              r80.0<1>:f    r58.0<1;1,0>:f    0x3F800000:f               {Compacted} //  ALU pipe: float; $150
        sync.nop                             null                             {Compacted,F@4}        // $99
        mov (32|M0)              r40.0<1>:f    r12.0<2;1,0>:bf                  {$6.dst}             //  ALU pipe: int; $99
        mul (32|M0)              r24.0<1>:f    r50.0<1;1,0>:f    r72.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $107
        math.inv (32|M0)         r94.0<1>:f    acc0.0<1;1,0>:f                                       //  ALU pipe: math; $133
        mul (32|M0)              r72.0<1>:f    acc2.0<1;1,0>:f   r40.0<1;1,0>:f   {Compacted,I@1}    //  ALU pipe: float; $99
        mov (32|M0)              r50.0<1>:f    r12.1<2;1,0>:bf                  {F@2}                //  ALU pipe: int; $108
        mul (32|M0)              r92.0<1>:f    r48.0<1;1,0>:f    r62.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $116
        math.inv (32|M0)         r66.0<1>:f    r26.0<1;1,0>:f                                        //  ALU pipe: math; $142
        mov (32|M0)              r76.0<1>:f    r14.0<2;1,0>:bf                                       //  ALU pipe: int; $117
        math.inv (32|M0)         r30.0<1>:f    r80.0<1;1,0>:f                                        //  ALU pipe: math; $151
        mul (32|M0)              r74.0<1>:f    r24.0<1;1,0>:f    r50.0<1;1,0>:f   {Compacted,I@2}    //  ALU pipe: float; $108
        mul (32|M0)              r82.0<1>:f    r46.0<1;1,0>:f    r88.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $125
        add (32|M0)              acc0.0<1>:f   r4.0<1;1,0>:f     0x3F800000:f               {M@3}    //  ALU pipe: float; $159
        sel (32|M0)   (ge)f0.0   acc2.0<1>:f   (abs)r72.0<1;1,0>:f  0x0:f            {F@5}           //  ALU pipe: float; $100
        mul (32|M0)              r88.0<1>:f    r92.0<1;1,0>:f    r76.0<1;1,0>:f   {A@1}              //  ALU pipe: float; $117 R{} IR{}{E:6,E:6,},  R{} IR{}{O:14,O:6,},  {BC=1}
        sel (32|M0)   (ge)f0.0   r80.0<1>:f    acc2.0<1;1,0>:f   (abs)r74.0<1;1,0>:f {A@1}           //  ALU pipe: float; $109
        mov (32|M0)              r76.0<1>:f    r14.1<2;1,0>:bf                  {F@2}                //  ALU pipe: int; $126
        math.inv (32|M0)         r4.0<1>:f     acc0.0<1;1,0>:f                                       //  ALU pipe: math; $160
        mul (32|M0)              r90.0<1>:f    r44.0<1;1,0>:f    r94.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $134
        mov (32|M0)              r6.0<1>:f     r16.0<2;1,0>:bf                                       //  ALU pipe: int; $135
        mul (32|M0)              r94.0<1>:f    r82.0<1;1,0>:f    r76.0<1;1,0>:f   {Compacted,I@2}    //  ALU pipe: float; $126
        mul (32|M0)              acc2.0<1>:f   r42.0<1;1,0>:f    r66.0<1;1,0>:f                      //  ALU pipe: float; $143
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   r80.0<1;1,0>:f    (abs)r88.0<1;1,0>:f {A@1}           //  ALU pipe: float; $118
        mov (32|M0)              r22.0<1>:f    r16.1<2;1,0>:bf                                       //  ALU pipe: int; $144
        mul (32|M0)              r8.0<1>:f     r90.0<1;1,0>:f    r6.0<1;1,0>:f    {Compacted,A@2}    //  ALU pipe: float; $135
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   (abs)r94.0<1;1,0>:f {F@4}           //  ALU pipe: float; $127
        mul (32|M0)              r28.0<1>:f    r60.0<1;1,0>:f    r30.0<1;1,0>:f   {Compacted}        //  ALU pipe: float; $152
        mul (32|M0)              r24.0<1>:f    acc2.0<1;1,0>:f   r22.0<1;1,0>:f   {Compacted,I@1}    //  ALU pipe: float; $144
        mov (32|M0)              r10.0<1>:f    r18.0<2;1,0>:bf                                       //  ALU pipe: int; $153
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   (abs)r8.0<1;1,0>:f {F@4}            //  ALU pipe: float; $136
        mul (32|M0)              acc2.0<1>:f   r68.0<1;1,0>:f    r4.0<1;1,0>:f    {Compacted}        //  ALU pipe: float; $161 R{} IR{}{E:2,E:2,},  R{} IR{}{O:2,O:2,},  {BC=2}
        mov (32|M0)              r56.0<1>:f    r18.1<2;1,0>:bf                                       //  ALU pipe: int; $162
        mul (32|M0)              r20.0<1>:f    r28.0<1;1,0>:f    r10.0<1;1,0>:f   {Compacted,A@2}    //  ALU pipe: float; $153
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   (abs)r24.0<1;1,0>:f {F@4}           //  ALU pipe: float; $145
        mul (32|M0)              r34.0<1>:f    acc2.0<1;1,0>:f   r56.0<1;1,0>:f   {Compacted,I@1}    //  ALU pipe: float; $162
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   (abs)r20.0<1;1,0>:f {F@3}           //  ALU pipe: float; $154
        sel (32|M0)   (ge)f0.0   r70.0<1>:f    acc0.0<1;1,0>:f   (abs)r34.0<1;1,0>:f {F@2}           //  ALU pipe: float; $163
(W)     mov (16|M0)              r26.0<1>:ud   r70.0<2;1,0>:ud                  {Compacted,F@1}      //  ALU pipe: int; $168
(W)     mov (16|M0)              r45.0<1>:ud   r70.1<2;1,0>:ud                  {Compacted}          //  ALU pipe: int; $168
(W)     sel (16|M0)   (ge)f0.0   r70.0<1>:f    r26.0<1;1,0>:f    r45.0<1;1,0>:f   {I@1}              //  ALU pipe: float; $168
(W)     mov (8|M0)               r4.0<1>:ud    r70.0<2;1,0>:ud                  {Compacted,F@1}      //  ALU pipe: int; $171
(W)     mov (8|M0)               r3.0<1>:ud    r70.1<2;1,0>:ud                  {Compacted}          //  ALU pipe: int; $171
(W)     sel (8|M0)    (ge)f0.0   r64.0<1>:f    r4.0<1;1,0>:f     r3.0<1;1,0>:f    {I@1}              //  ALU pipe: float; $171
        mov (32|M0)              r52.0<1>:ud   r64.0<1;4,0>:ud                  {F@1}                //  ALU pipe: int; $172
(W&~f0.0) jmpi                               _0_038                                                  // $173
// B007: Preds:{B006},  Succs:{B009}
_0_039:
(W)     mov (1|M0)               r2.5<1>:d     -1:w                                                  //  ALU pipe: int; $175
(W)     jmpi                                 _0_040                                                  // $176
// B008: Preds:{B006},  Succs:{B009}
_0_038:
(W)     asr (1|M0)               r2.12<1>:d    r2.6<0;1,0>:d     31:w                                //  ALU pipe: int; $178
(W)     add (1|M0)               r2.9<1>:d     r2.12<0;1,0>:d    r2.6<0;1,0>:d    {I@1}              //  ALU pipe: int; $179
(W)     xor (1|M0)               r3.2<1>:d     r2.9<0;1,0>:d     r2.12<0;1,0>:d   {I@1}              //  ALU pipe: int; $180
(W)     xor (1|M0)               cr0.0<1>:ud   cr0.0<0;1,0>:ud   0x30:uw              {A@1}          // $181
(W)     mov (1|M0)               r2.15<1>:f    r2.7<0;1,0>:ud                   {A@1}                //  ALU pipe: int; $182
(W)     mov (1|M0)               r2.14<1>:f    r3.2<0;1,0>:ud                   {I@3}                //  ALU pipe: int; $185
(W)     mov (1|M0)               r2.9<1>:ud    r2.15<0;1,0>:f                   {I@2}                //  ALU pipe: int; $183
(W)     math.inv (1|M0)          r4.0<1>:f     r2.15<0;1,0>:f                                        //  ALU pipe: math; $186
(W)     add (1|M0)               r3.0<1>:d     r2.7<0;1,0>:d     -r2.9<0;1,0>:d   {I@1}              //  ALU pipe: int; $184
(W)     mov (1|M0)               r2.9<1>:f     0xB4C00000:f                               {I@1}      //  ALU pipe: float; $187
(W)     mad (1|M0)               r3.4<1>:f     r4.0<0;0>:f       r2.9<0;0>:f       r4.0<0>:f        {A@1} //  ALU pipe: float; $187
(W)     mov (1|M0)               r2.9<1>:ud    r2.14<0;1,0>:f                   {F@1}                //  ALU pipe: int; $189
(W)     mul (1|M0)               r3.3<1>:f     r2.14<0;1,0>:f    r3.4<0;1,0>:f                       //  ALU pipe: float; $188
(W)     add (1|M0)               r3.1<1>:d     r3.2<0;1,0>:d     -r2.9<0;1,0>:d   {I@1}              //  ALU pipe: int; $190
(W)     mov (1|M0)               r3.3<1>:ud    r3.3<0;1,0>:f                    {F@1}                //  ALU pipe: int; $191
(W)     mov (2|M0)               r4.0<1>:f     r3.0<1;1,0>:ud                   {I@2}                //  ALU pipe: int; $192
(W)     mov (1|M0)               r3.0<1>:f     r3.3<0;1,0>:ud                   {I@2}                //  ALU pipe: int; $194
(W)     mad (1|M0)               r2.14<1>:f    r2.14<0;0>:f      r3.0<0;0>:f       -r2.15<0>:f      {I@1} //  ALU pipe: float; $196
(W)     mad (1|M0)               r2.9<1>:f     r4.1<0;0>:f       r3.0<0;0>:f       -r4.0<0>:f        //  ALU pipe: float; $198
(W)     add (1|M0)               r2.9<1>:f     r2.14<0;1,0>:f    r2.9<0;1,0>:f    {F@1}              //  ALU pipe: float; $199
(W)     mul (1|M0)               r2.9<1>:f     r3.4<0;1,0>:f     r2.9<0;1,0>:f    {F@1}              //  ALU pipe: float; $200
(W)     xor (1|M0)               cr0.0<1>:ud   cr0.0<0;1,0>:ud   0x30:uw              {A@1}          // $201
(W)     mov (1|M0)               r2.9<1>:ud    r2.9<0;1,0>:f                    {A@1}                //  ALU pipe: int; $202
(W)     xor (1|M0)               r2.15<1>:d    r2.12<0;1,0>:d    r2.8<0;1,0>:d                       //  ALU pipe: int; $204
(W)     add (1|M0)               r2.14<1>:d    r2.9<0;1,0>:d     r3.3<0;1,0>:d    {I@2}              //  ALU pipe: int; $203
(W)     mad (1|M0)               r2.9<1>:d     r3.2<0;0>:d       r2.14<0;0>:d      -r2.7<0>:d       {I@1} //  ALU pipe: int; $205
(W)     cmp (1|M0)    (ge)f2.0   r2.9<1>:ud    r2.9<0;1,0>:ud    r2.7<0;1,0>:ud   {I@1}              //  ALU pipe: int; $206
(W)     add3 (1|M0)              r2.9<1>:d     r2.14<0;0>:d      r2.15<0;0>:d      -r2.9<0>:d       {I@1} //  ALU pipe: int; $207
(W)     bfn.(s0^s1^s2) (1|M0)    r2.5<1>:ud    r2.9<0;0>:ud      r2.8<0;0>:ud      r2.12<0>:ud      {I@1} //  ALU pipe: int; $208
// B009: Preds:{B008, B007},  Succs:{B010, B011}
_0_040:
        mul (32|M0)              acc0.0<1>:f   r52.0<1;1,0>:f    0x3B124925:f                        //  ALU pipe: float; $212
        sel (32|M0)   (ge)f0.0   r80.0<1>:f    acc0.0<1;1,0>:f   0x36924925:f                        //  ALU pipe: float; $213
        add (32|M0)              r62.0<1>:d    r80.0<1;1,0>:d    -8388608:d               {F@1}      //  ALU pipe: int; $214
        cmp (32|M0)   (lt)f3.0   null<1>:ud    r62.0<1;1,0>:ud   0x7E000001:ud              {I@1}    //  ALU pipe: int; $215
(W)     mul (1|M0)               r2.9<1>:d     r2.5<0;1,0>:d     r1.14<0;1,0>:d                      //  ALU pipe: int; $210
        add3 (32|M0)             r40.0<1>:d    r2.6<0;0>:d       r85.0<1;0>:d      -r2.9<0>:d       {I@1} //  ALU pipe: int; $211
(f3.0)  goto (32|M0)                         _0_041            _0_041                                // $216
// B010: [inDivergent],  Preds:{B009},  Succs:{B012}
_0_042:
        cmp (32|M0)   (lt)f3.0   null<1>:ud    r80.0<1;1,0>:ud   0x800000:ud                         //  ALU pipe: int; $219
        mul (32|M0)              acc0.0<1>:f   r80.0<1;1,0>:f    0x5F800000:f                        //  ALU pipe: float; $218
(f3.0)  sel (32|M0)              r78.0<1>:f    acc0.0<1;1,0>:f   r80.0<1;1,0>:f                      //  ALU pipe: float; $220
        add (32|M0)              r16.0<1>:d    r78.0<1;1,0>:d    8388607:d               {F@1}       //  ALU pipe: int; $221
        shr (32|M0)              acc0.0<1>:ud  r16.0<1;1,0>:ud   23:w               {I@1}            //  ALU pipe: int; $222
        sel (32|M0)   (lt)f0.0   r12.0<1>:ud   acc0.0<1;1,0>:ud  0xFF:uw                             //  ALU pipe: int; $223
(W)     mov (1|M0)               r2.12<1>:f    0x1F800000:f                                          //  ALU pipe: float; $225
        shl (32|M0)              r76.0<1>:d    r12.0<1;1,0>:d    23:w               {I@1}            //  ALU pipe: int; $224
(f3.0)  sel (32|M0)              acc0.0<1>:f   r2.12<0;1,0>:f    0x3F800000:f               {F@1}    //  ALU pipe: float; $225
        mul (32|M0)              r92.0<1>:f    acc0.0<1;1,0>:f   r76.0<1;1,0>:f   {I@1}              //  ALU pipe: float; $226
        math.inv (32|M0)         r80.0<1>:f    r92.0<1;1,0>:f                   {F@1}                //  ALU pipe: math; $227
        goto (32|M0)                         _0_041            _0_043                                // $228
// B011: [inDivergent],  Preds:{B009},  Succs:{B012}
_0_041:
        join (32|M0)                         _0_043                                                  // 
L3024:
        add (32|M0)              acc0.0<1>:d   r80.0<1;1,0>:d    8388607:d               {M@1}       //  ALU pipe: int; $230
        and (32|M0)              r92.0<1>:d    acc0.0<1;1,0>:d   -8388608:d                          //  ALU pipe: int; $231
        add (32|M0)              r80.0<1>:d    -r92.0<1;1,0>:d   2130706432:d               {I@1}    //  ALU pipe: int; $232
// B012: Preds:{B011, B010},  Succs:{B013, B016}
_0_043:
        join (32|M0)                         L3088                                                   // 
L3088:
        mul (32|M0)              acc0.0<1>:f   r72.0<1;1,0>:f    r80.0<1;1,0>:f   {I@2}              //  ALU pipe: float; $234
        sel (32|M0)   (lt)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0x43E00000:f                        //  ALU pipe: float; $235
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0xC3E00000:f                        //  ALU pipe: float; $236
        mov (32|M0)              r90.0<2>:hf   acc0.0<1;1,0>:f                                       //  ALU pipe: int; $237
        mov (32|M0)              r51.0<1>:uw   r90.0<2;1,0>:uw                  {I@1}                //  ALU pipe: int; $237
        and (32|M0)   (eq)f2.0   null<1>:w     r51.0<1;1,0>:w    1:w               {I@1}             //  ALU pipe: int; $239
        mov (32|M0)              r4.0<1>:f     r51.0<1;1,0>:hf                                       //  ALU pipe: int; $238
(f2.0)  cmp (32|M0)   (ne)f2.0   null<1>:f     acc0.0<1;1,0>:f   r4.0<1;1,0>:f    {I@1}              //  ALU pipe: float; $241
        cmp (32|M0)   (gt)f3.0   null<1>:f     (abs)r4.0<1;1,0>:f  (abs)acc0.0<1;1,0>:f              //  ALU pipe: float; $243
        mul (32|M0)              acc0.0<1>:f   r74.0<1;1,0>:f    r80.0<1;1,0>:f                      //  ALU pipe: float; $248
        sel (32|M0)   (lt)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0x43E00000:f                        //  ALU pipe: float; $249
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0xC3E00000:f                        //  ALU pipe: float; $250
        mul (32|M0)              acc2.0<1>:f   r88.0<1;1,0>:f    r80.0<1;1,0>:f                      //  ALU pipe: float; $262
        mov (32|M0)              r46.0<2>:hf   acc0.0<1;1,0>:f                                       //  ALU pipe: int; $251
(W)     mov (1|M0)               r2.24<1>:w    -1:w                                                  //  ALU pipe: int; $244
        mov (32|M0)              r50.0<1>:uw   r46.0<2;1,0>:uw                  {I@2}                //  ALU pipe: int; $251
        sel (32|M0)   (lt)f0.0   acc2.0<1>:f   acc2.0<1;1,0>:f   0x43E00000:f                        //  ALU pipe: float; $263
(f3.0)  sel (32|M0)              r22.0<1>:w    r2.24<0;1,0>:w    1:w               {I@2}             //  ALU pipe: int; $244
        and (32|M0)   (eq)f3.0   null<1>:w     r50.0<1;1,0>:w    1:w               {A@2}             //  ALU pipe: int; $253
        mov (32|M0)              r56.0<1>:f    r50.0<1;1,0>:hf                                       //  ALU pipe: int; $252
        sel (32|M0)   (ge)f0.0   acc2.0<1>:f   acc2.0<1;1,0>:f   0xC3E00000:f                        //  ALU pipe: float; $264
(~f2.0) mov (32|M0)              r22.0<1>:w    0:w                                                   //  ALU pipe: int; $245
        mul (32|M0)              r82.0<1>:f    r94.0<1;1,0>:f    r80.0<1;1,0>:f                      //  ALU pipe: float; $276
        mov (32|M0)              r44.0<2>:hf   acc2.0<1;1,0>:f                                       //  ALU pipe: int; $265
        cmp (32|M0)   (gt)f2.0   null<1>:f     (abs)r56.0<1;1,0>:f  (abs)acc0.0<1;1,0>:f {I@3}       //  ALU pipe: float; $257
(f3.0)  cmp (32|M0)   (ne)f3.0   null<1>:f     acc0.0<1;1,0>:f   r56.0<1;1,0>:f                      //  ALU pipe: float; $255
        add (32|M0)              r22.0<1>:w    r22.0<1;1,0>:w    r51.0<1;1,0>:w   {I@2}              //  ALU pipe: int; $246
        mov (32|M0)              r46.0<1>:uw   r44.0<2;1,0>:uw                  {I@2}                //  ALU pipe: int; $265
        sel (32|M0)   (lt)f0.0   acc0.0<1>:f   r82.0<1;1,0>:f    0x43E00000:f               {F@3}    //  ALU pipe: float; $277
(f2.0)  sel (32|M0)              r19.0<1>:w    r2.24<0;1,0>:w    1:w                                 //  ALU pipe: int; $258
        mov (32|M0)              r54.0<1>:f    r46.0<1;1,0>:hf                  {I@2}                //  ALU pipe: int; $266
(W)     mov (32|M0)              r3.0<1>:hf8   r22.0<1;1,0>:hf                                       //  ALU pipe: int; $247
(~f3.0) mov (32|M0)              r19.0<1>:w    0:w                                                   //  ALU pipe: int; $259
        and (32|M0)   (eq)f2.0   null<1>:w     r46.0<1;1,0>:w    1:w               {F@3}             //  ALU pipe: int; $267
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0xC3E00000:f                        //  ALU pipe: float; $278
        cmp (32|M0)   (gt)f3.0   null<1>:f     (abs)r54.0<1;1,0>:f  (abs)acc2.0<1;1,0>:f {I@4}       //  ALU pipe: float; $271
        mov (32|M0)              r42.0<2>:hf   acc0.0<1;1,0>:f                                       //  ALU pipe: int; $279
(f2.0)  cmp (32|M0)   (ne)f2.0   null<1>:f     acc2.0<1;1,0>:f   r54.0<1;1,0>:f   {I@2}              //  ALU pipe: float; $269
        mov (32|M0)              r44.0<1>:uw   r42.0<2;1,0>:uw                  {I@1}                //  ALU pipe: int; $279
(f3.0)  sel (32|M0)              r16.0<1>:w    r2.24<0;1,0>:w    1:w                                 //  ALU pipe: int; $272
        and (32|M0)   (eq)f3.0   null<1>:w     r44.0<1;1,0>:w    1:w               {A@2}             //  ALU pipe: int; $281
        mov (32|M0)              r52.0<1>:f    r44.0<1;1,0>:hf                                       //  ALU pipe: int; $280
(~f2.0) mov (32|M0)              r16.0<1>:w    0:w                                                   //  ALU pipe: int; $273
        cmp (32|M0)   (gt)f2.0   null<1>:f     (abs)r52.0<1;1,0>:f  (abs)acc0.0<1;1,0>:f {I@2}       //  ALU pipe: float; $285
(f3.0)  cmp (32|M0)   (ne)f3.0   null<1>:f     acc0.0<1;1,0>:f   r52.0<1;1,0>:f                      //  ALU pipe: float; $283
        add (32|M0)              r16.0<1>:w    r16.0<1;1,0>:w    r46.0<1;1,0>:w   {I@1}              //  ALU pipe: int; $274
(f2.0)  sel (32|M0)              r15.0<1>:w    r2.24<0;1,0>:w    1:w                                 //  ALU pipe: int; $286
(~f3.0) mov (32|M0)              r15.0<1>:w    0:w                                                   //  ALU pipe: int; $287
(W)     mov (32|M0)              r5.0<1>:hf8   r16.0<1;1,0>:hf                  {I@3}                //  ALU pipe: int; $275
        add (32|M0)              r15.0<1>:w    r15.0<1;1,0>:w    r44.0<1;1,0>:w   {I@2}              //  ALU pipe: int; $288
        mul (32|M0)              acc0.0<1>:f   r8.0<1;1,0>:f     r80.0<1;1,0>:f                      //  ALU pipe: float; $290
        add (32|M0)              r19.0<1>:w    r19.0<1;1,0>:w    r50.0<1;1,0>:w                      //  ALU pipe: int; $260
(W)     mov (32|M0)              r6.0<1>:hf8   r15.0<1;1,0>:hf                  {I@2}                //  ALU pipe: int; $289
        sel (32|M0)   (lt)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0x43E00000:f                        //  ALU pipe: float; $291
(W)     mov (32|M0)              r4.0<1>:hf8   r19.0<1;1,0>:hf                  {I@2}                //  ALU pipe: int; $261
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0xC3E00000:f                        //  ALU pipe: float; $292
        mul (32|M0)              acc2.0<1>:f   r24.0<1;1,0>:f    r80.0<1;1,0>:f                      //  ALU pipe: float; $304
        mov (32|M0)              r32.0<2>:hf   acc0.0<1;1,0>:f                                       //  ALU pipe: int; $293
        mov (32|M0)              r42.0<1>:uw   r32.0<2;1,0>:uw                  {I@1}                //  ALU pipe: int; $293
        sel (32|M0)   (lt)f0.0   acc2.0<1>:f   acc2.0<1;1,0>:f   0x43E00000:f                        //  ALU pipe: float; $305
        mov (32|M0)              r50.0<1>:f    r42.0<1;1,0>:hf                  {I@1}                //  ALU pipe: int; $294
        and (32|M0)   (eq)f2.0   null<1>:w     r42.0<1;1,0>:w    1:w               {F@7}             //  ALU pipe: int; $295
        sel (32|M0)   (ge)f0.0   acc2.0<1>:f   acc2.0<1;1,0>:f   0xC3E00000:f                        //  ALU pipe: float; $306
        cmp (32|M0)   (gt)f3.0   null<1>:f     (abs)r50.0<1;1,0>:f  (abs)acc0.0<1;1,0>:f {I@2}       //  ALU pipe: float; $299
        mul (32|M0)              r72.0<1>:f    r20.0<1;1,0>:f    r80.0<1;1,0>:f                      //  ALU pipe: float; $318
        mov (32|M0)              r68.0<2>:hf   acc2.0<1;1,0>:f                                       //  ALU pipe: int; $307
(f2.0)  cmp (32|M0)   (ne)f2.0   null<1>:f     acc0.0<1;1,0>:f   r50.0<1;1,0>:f   {I@2}              //  ALU pipe: float; $297
        mov (32|M0)              r39.0<1>:uw   r68.0<2;1,0>:uw                  {I@1}                //  ALU pipe: int; $307
(f3.0)  sel (32|M0)              r14.0<1>:w    r2.24<0;1,0>:w    1:w                                 //  ALU pipe: int; $300
        sel (32|M0)   (lt)f0.0   acc0.0<1>:f   r72.0<1;1,0>:f    0x43E00000:f               {F@2}    //  ALU pipe: float; $319
        and (32|M0)   (eq)f3.0   null<1>:w     r39.0<1;1,0>:w    1:w               {I@2}             //  ALU pipe: int; $309
        mov (32|M0)              r74.0<1>:f    r39.0<1;1,0>:hf                                       //  ALU pipe: int; $308
        sel (32|M0)   (ge)f0.0   acc0.0<1>:f   acc0.0<1;1,0>:f   0xC3E00000:f                        //  ALU pipe: float; $320
(~f2.0) mov (32|M0)              r14.0<1>:w    0:w                                                   //  ALU pipe: int; $301
        mul (32|M0)              r30.0<1>:f    r34.0<1;1,0>:f    r80.0<1;1,0>:f                      //  ALU pipe: float; $332
        mov (32|M0)              r82.0<2>:hf   acc0.0<1;1,0>:f                                       //  ALU pipe: int; $321
        cmp (32|M0)   (gt)f2.0   null<1>:f     (abs)r74.0<1;1,0>:f  (abs)acc2.0<1;1,0>:f {I@3}       //  ALU pipe: float; $313
(f3.0)  cmp (32|M0)   (ne)f3.0   null<1>:f     acc2.0<1;1,0>:f   r74.0<1;1,0>:f                      //  ALU pipe: float; $311
        mov (32|M0)              r36.0<1>:uw   r82.0<2;1,0>:uw                  {I@1}                //  ALU pipe: int; $321
        sel (32|M0)   (lt)f0.0   acc2.0<1>:f   r30.0<1;1,0>:f    0x43E00000:f               {F@3}    //  ALU pipe: float; $333
(f2.0)  sel (32|M0)              r13.0<1>:w    r2.24<0;1,0>:w    1:w                                 //  ALU pipe: int; $314
        mov (32|M0)              r94.0<1>:f    r36.0<1;1,0>:hf                  {I@2}                //  ALU pipe: int; $322
        sel (32|M0)   (ge)f0.0   acc2.0<1>:f   acc2.0<1;1,0>:f   0xC3E00000:f                        //  ALU pipe: float; $334
(~f3.0) mov (32|M0)              r13.0<1>:w    0:w                                                   //  ALU pipe: int; $315
        and (32|M0)   (eq)f2.0   null<1>:w     r36.0<1;1,0>:w    1:w               {F@4}             //  ALU pipe: int; $323
        cmp (32|M0)   (gt)f3.0   null<1>:f     (abs)r94.0<1;1,0>:f  (abs)acc0.0<1;1,0>:f {I@3}       //  ALU pipe: float; $327
        mov (32|M0)              r60.0<2>:hf   acc2.0<1;1,0>:f                                       //  ALU pipe: int; $335
(f2.0)  cmp (32|M0)   (ne)f2.0   null<1>:f     acc0.0<1;1,0>:f   r94.0<1;1,0>:f   {I@2}              //  ALU pipe: float; $325
        mov (32|M0)              r35.0<1>:uw   r60.0<2;1,0>:uw                  {I@1}                //  ALU pipe: int; $335
(f3.0)  sel (32|M0)              r12.0<1>:w    r2.24<0;1,0>:w    1:w                                 //  ALU pipe: int; $328
        and (32|M0)   (eq)f3.0   null<1>:w     r35.0<1;1,0>:w    1:w               {A@2}             //  ALU pipe: int; $337
        mov (32|M0)              r62.0<1>:f    r35.0<1;1,0>:hf                                       //  ALU pipe: int; $336
(~f2.0) mov (32|M0)              r12.0<1>:w    0:w                                                   //  ALU pipe: int; $329
        cmp (32|M0)   (gt)f2.0   null<1>:f     (abs)r62.0<1;1,0>:f  (abs)acc2.0<1;1,0>:f {I@2}       //  ALU pipe: float; $341
(f3.0)  cmp (32|M0)   (ne)f3.0   null<1>:f     acc2.0<1;1,0>:f   r62.0<1;1,0>:f                      //  ALU pipe: float; $339
(f2.0)  sel (32|M0)              r11.0<1>:w    r2.24<0;1,0>:w    1:w                                 //  ALU pipe: int; $342
(~f3.0) mov (32|M0)              r11.0<1>:w    0:w                                                   //  ALU pipe: int; $343
        add (32|M0)              r11.0<1>:w    r11.0<1;1,0>:w    r35.0<1;1,0>:w   {I@1}              //  ALU pipe: int; $344
(W)     mov (32|M0)              r9.0<1>:hf8   r11.0<1;1,0>:hf                  {I@1}                //  ALU pipe: int; $345
        add (32|M0)              r14.0<1>:w    r14.0<1;1,0>:w    r42.0<1;1,0>:w                      //  ALU pipe: int; $302
        add (32|M0)              r12.0<1>:w    r12.0<1;1,0>:w    r36.0<1;1,0>:w                      //  ALU pipe: int; $330
        mov (16|M0)              r44.0<1>:d    r9.0<1;1,0>:ub                   {I@3}                //  ALU pipe: int; $346
        mov (16|M16)             r42.0<1>:d    r9.16<1;1,0>:ub                                       //  ALU pipe: int; $346
(W)     mov (32|M0)              r10.0<1>:hf8  r12.0<1;1,0>:hf                  {I@3}                //  ALU pipe: int; $331
        mov (16|M0)              r76.0<1>:q    r44.0<1;1,0>:d                   {Compacted,I@3}      //  ALU pipe: int; $346
        mov (16|M16)             r78.0<1>:q    r42.0<1;1,0>:d                   {Compacted,I@3}      //  ALU pipe: int; $346
        add (32|M0)              r13.0<1>:w    r13.0<1;1,0>:w    r39.0<1;1,0>:w                      //  ALU pipe: int; $316
        shl (32|M0)              r32.0<1>:q    r76.0<1;1,0>:q    56:w               {I@2}            //  ALU pipe: int; $347
        mov (16|M16)             r39.0<1>:d    r10.16<1;1,0>:ub                                      //  ALU pipe: int; $348
        mov (16|M0)              r76.0<1>:d    r10.0<1;1,0>:ub                                       //  ALU pipe: int; $348
        mov (16|M16)             r74.0<1>:q    r39.0<1;1,0>:d                   {Compacted,I@2}      //  ALU pipe: int; $348
        mov (16|M0)              r72.0<1>:q    r76.0<1;1,0>:d                   {Compacted,I@2}      //  ALU pipe: int; $348
        shl (32|M0)              r28.0<1>:q    r72.0<1;1,0>:q    48:w               {I@1}            //  ALU pipe: int; $349
(W)     mov (32|M0)              r8.0<1>:hf8   r13.0<1;1,0>:hf                                       //  ALU pipe: int; $317
        mov (16|M16)             r20.0<1>:d    r30.0<2;1,0>:d                   {Compacted,I@2}      //  ALU pipe: int; $351
        mov (16|M16)             r19.0<1>:d    r30.1<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $353
(W)     mov (32|M0)              r7.0<1>:hf8   r14.0<1;1,0>:hf                                       //  ALU pipe: int; $303
        mov (16|M0)              r22.0<1>:d    r28.0<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $350
        mov (16|M0)              r46.0<1>:d    r28.1<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $352
        mov (16|M0)              r36.0<1>:d    r8.0<1;1,0>:ub                   {I@6}                //  ALU pipe: int; $354
        or (16|M16)              r77.0<1>:d    r34.0<2;1,0>:d    r20.0<1;1,0>:d   {Compacted,I@6}    //  ALU pipe: int; $351
        or (16|M16)              r47.0<1>:d    r34.1<2;1,0>:d    r19.0<1;1,0>:d   {Compacted,I@6}    //  ALU pipe: int; $353
        mov (16|M16)             r35.0<1>:d    r8.16<1;1,0>:ub                                       //  ALU pipe: int; $354
        or (16|M0)               r76.0<1>:d    r32.0<2;1,0>:d    r22.0<1;1,0>:d   {Compacted,I@6}    //  ALU pipe: int; $350
        or (16|M0)               r46.0<1>:d    r32.1<2;1,0>:d    r46.0<1;1,0>:d   {Compacted,I@6}    //  ALU pipe: int; $352
        mov (16|M0)              r88.0<1>:q    r36.0<1;1,0>:d                   {Compacted,I@6}      //  ALU pipe: int; $354
        mov (16|M0)              r34.0<1>:d    r7.0<1;1,0>:ub                                        //  ALU pipe: int; $360
        mov (16|M16)             r90.0<1>:q    r35.0<1;1,0>:d                   {Compacted,I@5}      //  ALU pipe: int; $354
        mov (16|M16)             r33.0<1>:d    r7.16<1;1,0>:ub                                       //  ALU pipe: int; $360
        mov (16|M16)             r31.0<1>:d    r6.16<1;1,0>:ub                                       //  ALU pipe: int; $366
        mov (16|M0)              r32.0<1>:d    r6.0<1;1,0>:ub                                        //  ALU pipe: int; $366
        mov (16|M0)              r68.0<1>:q    r34.0<1;1,0>:d                   {Compacted,I@5}      //  ALU pipe: int; $360
        shl (32|M0)              r80.0<1>:q    r88.0<1;1,0>:q    40:w               {Compacted,I@5}  //  ALU pipe: int; $355
        mov (16|M16)             r70.0<1>:q    r33.0<1;1,0>:d                   {I@5}                //  ALU pipe: int; $360
        mov (16|M0)              r30.0<1>:d    r5.0<1;1,0>:ub                                        //  ALU pipe: int; $372
        mov (16|M16)             r29.0<1>:d    r5.16<1;1,0>:ub                                       //  ALU pipe: int; $372
        mov (16|M16)             r62.0<1>:q    r31.0<1;1,0>:d                   {Compacted,A@1}      //  ALU pipe: int; $366
        mov (16|M0)              r60.0<1>:q    r32.0<1;1,0>:d                   {Compacted,I@7}      //  ALU pipe: int; $366
        shl (32|M0)              r64.0<1>:q    r68.0<1;1,0>:q    32:w               {Compacted,I@5}  //  ALU pipe: int; $361
        mov (16|M0)              r18.0<1>:d    r80.0<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $356
        mov (16|M16)             r17.0<1>:d    r82.0<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $357
        mov (16|M0)              r16.0<1>:d    r80.1<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $358
        mov (16|M16)             r15.0<1>:d    r82.1<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $359
        mov (16|M16)             r23.0<1>:d    r4.16<1;1,0>:ub                                       //  ALU pipe: int; $374
        mov (16|M0)              r28.0<1>:d    r4.0<1;1,0>:ub                                        //  ALU pipe: int; $374
        mov (16|M0)              r52.0<1>:q    r30.0<1;1,0>:d                   {Compacted,I@7}      //  ALU pipe: int; $372
        mov (16|M16)             r54.0<1>:q    r29.0<1;1,0>:d                   {Compacted,I@7}      //  ALU pipe: int; $372
        shl (32|M0)              r56.0<1>:q    r60.0<1;1,0>:q    24:w               {Compacted,I@7}  //  ALU pipe: int; $367
        mov (16|M0)              r14.0<1>:d    r64.0<2;1,0>:d                   {Compacted,I@7}      //  ALU pipe: int; $362
        mov (16|M16)             r13.0<1>:d    r66.0<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $363
        mov (16|M0)              r12.0<1>:d    r64.1<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $364
        mov (16|M16)             r11.0<1>:d    r66.1<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $365
        or (16|M0)               acc0.0<1>:d   r76.0<1;1,0>:d    r18.0<1;1,0>:d                      //  ALU pipe: int; $356
        or (16|M16)              acc1.0<1>:d   r77.0<1;1,0>:d    r17.0<1;1,0>:d                      //  ALU pipe: int; $357
        or (16|M0)               acc2.0<1>:d   r46.0<1;1,0>:d    r16.0<1;1,0>:d                      //  ALU pipe: int; $358
        or (16|M16)              acc3.0<1>:d   r47.0<1;1,0>:d    r15.0<1;1,0>:d                      //  ALU pipe: int; $359 R{} IR{}{O:7,O:7,},  {BC=1}
        mov (16|M16)             r50.0<1>:q    r23.0<1;1,0>:d                   {Compacted}          //  ALU pipe: int; $374
        mov (16|M0)              r48.0<1>:q    r28.0<1;1,0>:d                   {Compacted}          //  ALU pipe: int; $374
        shl (32|M0)              r24.0<1>:q    r52.0<1;1,0>:q    16:w               {Compacted}      //  ALU pipe: int; $373
        mov (16|M0)              r10.0<1>:d    r56.0<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $368
        mov (16|M16)             r9.0<1>:d     r58.0<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $369
        mov (16|M0)              r8.0<1>:d     r56.1<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $370
        mov (16|M16)             r6.0<1>:d     r58.1<2;1,0>:d                                        //  ALU pipe: int; $371
        or (16|M0)               acc0.0<1>:d   acc0.0<1;1,0>:d   r14.0<1;1,0>:d                      //  ALU pipe: int; $362
        or (16|M16)              acc1.0<1>:d   acc1.0<1;1,0>:d   r13.0<1;1,0>:d                      //  ALU pipe: int; $363
        or (16|M0)               acc2.0<1>:d   acc2.0<1;1,0>:d   r12.0<1;1,0>:d                      //  ALU pipe: int; $364
        or (16|M16)              acc3.0<1>:d   acc3.0<1;1,0>:d   r11.0<1;1,0>:d                      //  ALU pipe: int; $365
        shl (32|M0)              r20.0<1>:q    r48.0<1;1,0>:q    8:w               {Compacted,I@7}   //  ALU pipe: int; $375
        mov (16|M0)              r4.0<1>:d     r24.0<2;1,0>:d                   {Compacted,I@7}      //  ALU pipe: int; $380
        mov (16|M16)             r95.0<1>:d    r26.0<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $381
        mov (16|M0)              r94.0<1>:d    r24.1<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $382
        mov (16|M16)             r90.0<1>:d    r26.1<2;1,0>:d                                        //  ALU pipe: int; $383
        or (16|M0)               acc0.0<1>:d   acc0.0<1;1,0>:d   r10.0<1;1,0>:d                      //  ALU pipe: int; $368
        or (16|M16)              acc1.0<1>:d   acc1.0<1;1,0>:d   r9.0<1;1,0>:d                       //  ALU pipe: int; $369
        or (16|M0)               acc2.0<1>:d   acc2.0<1;1,0>:d   r8.0<1;1,0>:d                       //  ALU pipe: int; $370
        or (16|M16)              acc3.0<1>:d   acc3.0<1;1,0>:d   r6.0<1;1,0>:d                       //  ALU pipe: int; $371
        mov (32|M0)              r60.0<1>:d    r3.0<1;1,0>:ub                                        //  ALU pipe: int; $386
        cmp (32|M0)   (lt)f2.0   r57.0<1>:d    r40.0<1;1,0>:d    0:w                                 //  ALU pipe: int; $390
        mov (16|M0)              r53.0<1>:d    r20.0<2;1,0>:d                   {Compacted,I@7}      //  ALU pipe: int; $376
        mov (16|M16)             r54.0<1>:d    r22.0<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $377
        mov (16|M0)              r34.0<1>:d    r20.1<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $378
        mov (16|M16)             r35.0<1>:d    r22.1<2;1,0>:d                   {Compacted}          //  ALU pipe: int; $379
        or (16|M0)               r50.0<1>:d    acc0.0<1;1,0>:d   r4.0<1;1,0>:d                       //  ALU pipe: int; $380
        or (16|M16)              r51.0<1>:d    acc1.0<1;1,0>:d   r95.0<1;1,0>:d                      //  ALU pipe: int; $381
        or (16|M0)               acc0.0<1>:d   acc2.0<1;1,0>:d   r94.0<1;1,0>:d                      //  ALU pipe: int; $382
        or (16|M16)              acc1.0<1>:d   acc3.0<1;1,0>:d   r90.0<1;1,0>:d                      //  ALU pipe: int; $383
        add3 (32|M0)             r62.0<1>:d    r37.0<1;0>:d      -r2.9<0;0>:d      3:w               //  ALU pipe: int; $389
(W)     mov (1|M0)               s0.2<1>:q     r1.2<0;1,0>:q                                         //  ALU pipe: int; $388
        bfn.(s0|s1|s2) (32|M0)   r30.0<1>:ud   r50.0<1;0>:ud     r53.0<1;0>:ud     r60.0<1>:ud      {I@5} //  ALU pipe: int; $387
        or (16|M0)               r32.0<1>:d    acc0.0<1;1,0>:d   r34.0<1;1,0>:d                      //  ALU pipe: int; $384
        or (16|M16)              r33.0<1>:d    acc1.0<1;1,0>:d   r35.0<1;1,0>:d                      //  ALU pipe: int; $385
        sendg.ugm (32|M0)        null     r37:2  r30:4  s0.16  0x100000005084 {I@1,$3} // rd:0 B; store.ugm.d32x2.a32s [s0.16+0x8*src0] // $388
        bfn.(s0&s1|~s0&s2) (32|M0)   r54.0<1>:ud  r57.0<1;0>:ud  r62.0<1;0>:ud     r40.0<1>:ud       //  ALU pipe: int; $391
(f1.0)  goto (32|M0)                         _0_044            _0_044                                // $392
// B013: [inDivergent],  Preds:{B012},  Succs:{B014}
_0_045:
        mov (32|M0)              r4.0<1>:f     r85.0<1;1,0>:f                   {Compacted}          //  ALU pipe: float; $394
        mov (32|M0)              r9.0<1>:d     0:w                               {Compacted}         //  ALU pipe: int; $395
// B014: [inDivergent],  Preds:{B015, B013},  Succs:{B015, B017}
_0_046:
(W)     mov (1|M0)               s0.2<1>:q     r1.5<0;1,0>:q                    {$3.src}             //  ALU pipe: int; $397
        add (32|M0)              r6.0<1>:d     r4.0<1;1,0>:d     32:w               {F@1}            //  ALU pipe: int; $400
        sendg.ugm (32|M0)        r50      r4:2  null:0  s0.16  0x100000001000 {I@2,$7} // rd:128 B; load.ugm.d32.a32u [s0.16+0x4*src0] // $397
        cmp (32|M0)   (gt)f3.0   null<1>:d     r6.0<1;1,0>:d     r2.0<0;1,0>:d    {I@1}              //  ALU pipe: int; $401
        cmp (32|M0)   (le)f2.0   r48.0<1>:d    r50.0<1;1,0>:d    r2.5<0;1,0>:d    {$7.dst}           //  ALU pipe: int; $398
        add3 (32|M0)             r9.0<1>:d     r9.0<1;0>:d       -r48.0<1;0>:d     0:w               {I@1} //  ALU pipe: int; $399
(f3.0)  goto (32|M0)                         _0_044            _0_047                                // $402
// B015: [inDivergent],  Preds:{B014},  Succs:{B014}
_0_048:
        mov (32|M0)              r4.0<1>:f     r6.0<1;1,0>:f                    {Compacted}          //  ALU pipe: float; $404
(W)     jmpi                                 _0_046                                                  // $405
// B016: [inDivergent],  Preds:{B012},  Succs:{B017}
_0_044:
        join (32|M0)                         _0_047                                                  // 
L6008:
        mov (32|M0)              r9.0<1>:d     0:w                               {Compacted}         //  ALU pipe: int; $407
// B017: Preds:{B016, B014},  Succs:{B018, B022}
_0_047:
        join (32|M0)                         L6032                                                   // 
L6032:
(W)     mov (32|M0)              r17.0<1>:d    0:w                                                   //  ALU pipe: int; $409
        mov (32|M0)              r17.0<1>:f    r9.0<1;1,0>:f                    {Compacted,I@1}      //  ALU pipe: float; $410
(W)     add (16|M0)              r56.0<1>:d    r17.0<1;1,0>:d    r18.0<1;1,0>:d   {Compacted,F@1}    //  ALU pipe: int; $411
(W)     mov (8|M0)               r3.0<1>:d     r56.8<1;1,0>:d                   {Compacted,I@1}      //  ALU pipe: int; $412
(W)     add (8|M0)               r4.0<1>:d     r56.0<1;1,0>:d    r3.0<1;1,0>:d    {Compacted,I@1}    //  ALU pipe: int; $412
(W)     mov (4|M0)               r3.0<1>:d     r4.4<1;1,0>:d                    {Compacted,I@1}      //  ALU pipe: int; $413
(W)     add (4|M0)               r4.0<1>:d     r4.0<1;1,0>:d     r3.0<1;1,0>:d    {Compacted,I@1}    //  ALU pipe: int; $413
(W)     mov (2|M0)               r3.0<1>:d     r4.2<1;1,0>:d                    {Compacted,I@1}      //  ALU pipe: int; $414
(W)     add (2|M0)               r3.0<1>:d     r4.0<1;1,0>:d     r3.0<1;1,0>:d    {Compacted,I@1}    //  ALU pipe: int; $414
(W)     add (1|M0)               r2.9<1>:d     r3.0<0;1,0>:d     r3.1<0;1,0>:d    {I@1}              //  ALU pipe: int; $415
(W)     cmp (32|M0)   (gt)f3.0   null<1>:d     r2.9<0;1,0>:d     r2.0<0;1,0>:d    {I@1}              //  ALU pipe: int; $416
(W&~f3.0) cmp (32|M0) (lt)f3.0   null<1>:d     r2.9<0;1,0>:d     1:w                                 //  ALU pipe: int; $417
(W&f3.0) jmpi                                _0_049                                                  // $419
// B018: Preds:{B017},  Succs:{B019, B022}
_0_050:
        and (32|M0)   (eq)f2.0   null<1>:d     r40.0<1;1,0>:d    3:w                                 //  ALU pipe: int; $421
(~f2.0) goto (32|M0)                         _0_049            _0_049                                // $423
// B019: [inDivergent],  Preds:{B018},  Succs:{B020, B022}
_0_051:
(W)     add (1|M0)               r3.0<1>:d     r2.9<0;1,0>:d     -1:w               {Compacted}      //  ALU pipe: int; $428
        shr (32|M0)              r4.0<1>:ud    r92.0<1;1,0>:ud   23:w                                //  ALU pipe: int; $425
(W)     shl (1|M0)               r2.7<1>:q     r3.0<0;1,0>:ud    2:w               {I@2}             //  ALU pipe: int; $430
(W)     mov (1|M0)               r6.0<1>:d     r2.9<0;1,0>:d                    {Compacted}          //  ALU pipe: int; $437
(W)     mov (1|M0)               s0.2<1>:q     r1.5<0;1,0>:q                    {$3.src}             //  ALU pipe: int; $438
(W)     add (1|M0)               r10.0<1>:q    r2.5<0;1,0>:q     r2.7<0;1,0>:q    {I@3}              //  ALU pipe: int; $433
        mov (32|M0)              r64.0<4>:b    r4.0<1;1,0>:d                                         //  ALU pipe: int; $426
(W)     sendg.ugm (1|M0)         r6       r6:1  null:0  s0.16  0x100000001400 {I@3,$8} // rd:4 B; load.ugm.d32t.a32u [s0.16+0x4*src0] // $438
(W)     sendg.ugm (1|M0)         r4       r3:1  null:0  s0.16  0x100000001400 {I@1,$9} // rd:4 B; load.ugm.d32t.a32u [s0.16+0x4*src0] // $432
(W)     sendg.ugm (1|M0)         r5       r10:1  null:0  0x9480 {$10} // rd:8 B; load.ugm.d32x2t.a64 [src0] // $434
        mov (32|M0)              r3.0<1>:b     r64.0<4;1,0>:b                   {$9.src}             //  ALU pipe: int; $426
        asr (32|M0)              r48.0<1>:d    r54.0<1;1,0>:d    2:w                                 //  ALU pipe: int; $427
        mov (32|M0)              r80.0<1>:ud   r3.0<1;1,0>:ub                   {I@2}                //  ALU pipe: int; $445
        mov (16|M0)              r8.0<2>:d     r48.0<1;1,0>:d                   {I@2}                //  ALU pipe: int; $440
        mov (16|M16)             r92.0<2>:d    r49.0<1;1,0>:d                                        //  ALU pipe: int; $440
        sync.nop                             null                             {$9.dst}               // $447
(W)     add (1|M0)               r2.12<1>:d    r6.0<0;1,0>:d     -r4.0<0;1,0>:d   {$8.dst}           //  ALU pipe: int; $447
(W)     add (1|M0)               r3.0<1>:d     r5.1<0;1,0>:d     -r5.0<0;1,0>:d   {$10.dst}          //  ALU pipe: int; $435
(W)     mul (1|M0)               r3.1<1>:q     r5.0<0;1,0>:d     r2.1<0;1,0>:d                       //  ALU pipe: int; $439
(W)     cmp (32|M0)   (lt)f2.0   null<1>:d     r2.12<0;1,0>:d    r3.0<0;1,0>:d    {I@2}              //  ALU pipe: int; $449
(W)     add (1|M0)               r3.1<1>:d     r2.5<0;1,0>:d     -r4.0<0;1,0>:d                      //  ALU pipe: int; $436
(W)     add3 (1|M0)              r3.4<1>:d     r6.0<0;0>:d       -r4.0<0;0>:d      -1:w               //  ALU pipe: int; $448
        mul (16|M0)              r44.0<1>:q    r8.0<2;1,0>:d     r3.0<0;1,0>:d                       //  ALU pipe: int; $440
        mul (16|M16)             r46.0<1>:q    r92.0<2;1,0>:d    r3.0<0;1,0>:d                       //  ALU pipe: int; $440
(W)     add (1|M0)               r3.1<1>:q     r3.1<0;1,0>:q     r1.3<0;1,0>:q    {I@6}              //  ALU pipe: int; $441
(W)     mov (1|M0)               r2.7<1>:q     r3.1<0;1,0>:d                    {I@5}                //  ALU pipe: int; $443
(W&f2.0) cmp (32|M0)  (eq)f2.0   null<1>:d     r3.1<0;1,0>:d     r3.4<0;1,0>:d    {I@5}              //  ALU pipe: int; $450
        add (32|M0)              r40.0<1>:q    r3.1<0;1,0>:q     r44.0<1;1,0>:q   {Compacted,I@3}    //  ALU pipe: int; $442
(W)     mov (1|M0)               s0.3<1>:q     r2.7<0;1,0>:q                    {I@3}                //  ALU pipe: int; $446
        add (32|M0)              r36.0<1>:q    r40.0<1;1,0>:q    r2.7<0;1,0>:q    {Compacted,I@2}    //  ALU pipe: int; $444
        sendg.ugm (32|M0)        null     r40:4  r80:2  s0.24  0xA004 {I@2,$4} // rd:0 B; store.ugm.d8u32.a64 [s0.24+src0] // $446
(~f2.0) goto (32|M0)                         _0_049            _0_049                                // $452
// B020: Preds:{B019},  Succs:{B021}
_L_k0_0_preHeader:
_0_052:
// B021: [inDivergent],  Preds:{B020, B021},  Succs:{B022, B021}
(W)     add3 (1|M0)              r2.9<1>:d     r2.12<0;0>:d      -r2.5<0;0>:d      r4.0<0>:d         //  ALU pipe: int; $454
(W)     add (1|M0)               r2.12<1>:d    r2.12<0;1,0>:d    1:w                                 //  ALU pipe: int; $458
(W)     mov (1|M0)               r2.7<1>:q     r2.9<0;1,0>:d                    {I@2}                //  ALU pipe: int; $455
        mov (32|M0)              r46.0<1>:ud   0x0:uw                              {$2.src}          //  ALU pipe: int; $456
(W)     mov (1|M0)               s0.2<1>:q     r2.7<0;1,0>:q                    {I@2}                //  ALU pipe: int; $457
(W)     cmp (32|M0)   (lt)f3.0   null<1>:d     r2.12<0;1,0>:d    r3.0<0;1,0>:d                       //  ALU pipe: int; $459
        sendg.ugm (32|M0)        null     r36:4  r46:2  s0.16  0xA004 {I@2,$2} // rd:0 B; store.ugm.d8u32.a64 [s0.16+src0] // $457
(W&f3.0) jmpi                                _L_k0_0_preHeader                                       // $460
// B022: Preds:{B021, B019, B018, B017},  Succs:{B023, B003}
_0_049:
        join (32|M0)                         L6832                                                   // 
L6832:
(W)     add (1|M0)               r2.6<1>:d     r2.6<0;1,0>:d     r2.2<0;1,0>:d                       //  ALU pipe: int; $462
(W)     cmp (32|M0)   (lt)f2.0   null<1>:d     r2.6<0;1,0>:d     r2.13<0;1,0>:d   {I@1}              //  ALU pipe: int; $463
(W&f2.0) jmpi                                _0_034                                                  // $464
// B023: Preds:{B022, B001},  Succs:{}
_0_032:
(W)     sendg.gtwy (1|M0)        null     r0:1  null:0  0x0 {EOT,$11} // rd:0 B; end of thread       // $466
L6896:
(W)     mov (16|M0)              null<1>:ud    0xC0599BB5:ud                                         // 
(W)     mov (16|M0)              null<1>:ud    0x2CC4E069:ud                                         // 
(W)     mov (16|M0)              null<1>:ud    0x0:ud                                                // 
(W)     mov (16|M0)              null<1>:ud    0x31:ud                                               // 
//.BankConflicts: 4
//.ByteRMWs: 1
//
//.numALUInst: 450
//.accSubDef: 66
//.accSubUse: 83
//.accSubCandidateDef: 98
//.accSubCandidateUse: 115
//
//
//.singlePipeAtOneDistNum: 93
//.allAtOneDistNum: 19
//.syncInstCount: 3
//.tokenReuseCount: 0
//.AfterWriteTokenDepCount: 8
//.AfterReadTokenDepCount: 8
