// Native regression of the eight-key parser. No order submission or fault injection.
bool T8CheckOne(const string id,const string json,const string policy,const bool expected)
{
   RE28MapResult data;
   bool parsed=RE28ParseMap(json,data);
   bool actual=parsed && data.valid && RE28IsLowerHex64(policy) && data.hash==policy &&
               data.hash==RE28_FROZEN_MAP_HASH && data.canonical_bytes==RE28_V12_MAP_BYTES;
   if(actual!=expected) Print("E8_VECTOR_MISMATCH ",id," ",data.reason);
   return actual==expected;
}
bool T8CheckMap()
{
   int pass=0;
   if(T8CheckOne("eight_ids","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":6801}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",true))pass++;
   if(T8CheckOne("reversed_keys","\n{\t\"S8\":6801,\n  \"S7\":26082152,\n  \"S6\":6601,\n  \"S5\":6501,\n  \"S4\":6401,\n  \"S3\":6301,\n  \"S2\":6201,\n  \"S1\":6101 }\n","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",true))pass++;
   if(T8CheckOne("unique_escape","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"\\u0053\\u0038\":6801}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",true))pass++;
   if(T8CheckOne("v2_missing_S8","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("v2_missing_S7","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S8\":6801}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("v2_ninth_id","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":6801,\"S9\":6901}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("lowercase","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"s8\":6801}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("padded_key","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S08\":6801}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("suffix_whitespace","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8 \":6801}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("zero_width_key","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S\\u200b8\":6801}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("embedded_zero","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\\u0000\":6801}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("duplicate_key","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":6801,\"S8\":6801}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("duplicate_changed","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":6801,\"S8\":6802}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("duplicate_escaped","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":6801,\"\\u0053\\u0038\":6802}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("escaped_first","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S\\u0038\":6801,\"S8\":6801}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("duplicate_S1_before_missing_S8","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S1\":6101}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("duplicate_magic_S8_S7","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":26082152}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("duplicate_magic_S8_S4","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":6401}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("quoted","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":\"6801\"}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("zero","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":0}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("negative","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":-6801}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("fraction","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":6801.0}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("exponent","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":6801e0}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("overflow","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":9223372036854775808}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("null_value","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":null}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("bool_value","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":true}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("object_value","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":{}}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("array_value","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":[6801]}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("leading_zero","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":06801}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("plus","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":+6801}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("comment","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":6801/*ok*/}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("trailing_comma","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":6801,}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("more_json","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":6801}{}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("truncated","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":680","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("bom_raw","﻿{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":6801}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("array_root","[{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":6801}]","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("known_intraday","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":26082102}","4bc6342ae8c163d825c9a818713acad57028a42e2ed45b17fcc2c1f3b66a4567",false))pass++;
   if(T8CheckOne("known_swing","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":26082303}","7731c34a683e6606d645417837f452f686dfeaccef14dad38a26e0d586c93634",false))pass++;
   if(T8CheckOne("operator_edits_map_only","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":6802}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd",false))pass++;
   if(T8CheckOne("operator_edits_S8_and_hash","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":6802}","e4d510e288ba157fa1260b7d71d3d5415075f99e643ca721b27d998d13f42500",false))pass++;
   if(T8CheckOne("operator_edits_S7_and_hash","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082153,\"S8\":6801}","44a0e2a653da264321a22dd0be9257fb29e7f2cc80ea6da36571a352770ab952",false))pass++;
   if(T8CheckOne("operator_swaps_ids_and_hash","{\"S1\":6201,\"S2\":6101,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":6801}","9d5890662a5e76eaa4b1257b4e704d4fd778c16659c881979425952d3a6495d1",false))pass++;
   if(T8CheckOne("v2_wrong_digest_legacy","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":6801}","4f399760e585925f19469972e8cd2a27b00515533c718acaff2298f54e08a5ce",false))pass++;
   if(T8CheckOne("v2_wrong_digest_oldhead","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":6801}","e099934c4eac668ec2051aab41e4f7b4668c77d15372d2b07ed1f608869841e7",false))pass++;
   if(T8CheckOne("v2_wrong_digest_noLF","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":6801}","1dcf492779e76279b8e344a09feedb6d92b2a8a2623b85b61fb4fa5ece3aa15b",false))pass++;
   if(T8CheckOne("v2_wrong_digest_crlf","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":6801}","399e7418bc24480f0fce5c2bb57d1959b01332bcbe49b667e70e500aed3a682c",false))pass++;
   if(T8CheckOne("v2_wrong_digest_bom","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":6801}","22b01762e8fe830afb1091167cada9159462f726c25e9f655202b1bd814b0174",false))pass++;
   if(T8CheckOne("v2_wrong_digest_NUL","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":6801}","bbef5e4d7a66cf2b8443ddf03d4d6d5e1d7e5ebd35634cdcbc55414700ecd464",false))pass++;
   if(T8CheckOne("hash_uppercase","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":6801}","E09D68CC5115F0D33CD9DB85C0DE95060EDA7E69338EEC9D0442AF394B0755BD",false))pass++;
   if(T8CheckOne("hash_whitespace","{\"S1\":6101,\"S2\":6201,\"S3\":6301,\"S4\":6401,\"S5\":6501,\"S6\":6601,\"S7\":26082152,\"S8\":6801}","e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd\n",false))pass++;
   Print("E8_MAP_TEST ",pass,"/50");
   return pass==50;
}
