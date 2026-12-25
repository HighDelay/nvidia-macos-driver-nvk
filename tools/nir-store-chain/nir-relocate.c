/* Check same-bucket source relocation and copy-on-write behavior. */
#include "nir.h"
#include "nir_builder.h"
#include <stdlib.h>
#include <stdio.h>
#define REQUIRE(x) do { if (!(x)) { fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#x); exit(1); } } while (0)
static const nir_shader_compiler_options opts = { 0 };
static nir_deref_instr *elem(nir_builder *b, nir_variable *v, unsigned n) {
   return nir_build_deref_array_imm(b,nir_build_deref_var(b,v),n);
}
static void expect(nir_builder *b, nir_variable *sink, int expected, nir_variable *origin) {
   unsigned stores = 0;
   nir_foreach_block(block,b->impl) {
      nir_foreach_instr(ins,block) {
         if (ins->type != nir_instr_type_intrinsic) continue;
         nir_intrinsic_instr *it=nir_instr_as_intrinsic(ins);
         if (it->intrinsic != nir_intrinsic_store_deref) continue;
         nir_deref_instr *d=nir_src_as_deref(it->src[0]);
         if(nir_deref_instr_get_variable(d)!=sink) continue;
         stores++;
         if (origin) {
            REQUIRE(nir_def_instr(it->src[1].ssa)->type == nir_instr_type_intrinsic);
            nir_intrinsic_instr *load = nir_instr_as_intrinsic(nir_def_instr(it->src[1].ssa));
            REQUIRE(load->intrinsic == nir_intrinsic_load_deref);
            if (nir_deref_instr_get_variable(nir_src_as_deref(load->src[0])) != origin) fprintf(stderr,"saw %s expected %s\n",nir_deref_instr_get_variable(nir_src_as_deref(load->src[0]))->name,origin->name);
            REQUIRE(nir_deref_instr_get_variable(nir_src_as_deref(load->src[0])) == origin);
         } else {
            REQUIRE(nir_src_is_const(it->src[1]));
            REQUIRE(nir_src_as_int(it->src[1])==expected);
         }
      }
   }
   REQUIRE(stores==1);
}
/* The next append triggers compaction, moving slots [128..255] to [0..127].
 * Check sources in both the discarded and the retained half, including a
 * chain of non-SSA copies and parent/child buckets. */
static void test(unsigned n, unsigned src, unsigned kind, bool cross) {
   nir_builder b = nir_builder_init_simple_shader(MESA_SHADER_COMPUTE,&opts,"relocation");
   nir_variable *v = nir_local_variable_create(b.impl,glsl_array_type(glsl_int_type(), n+1,0),"a");
   nir_variable *original = cross ? nir_variable_create(b.shader,nir_var_shader_temp,glsl_int_type(),"origin") : nir_local_variable_create(b.impl,glsl_int_type(),"origin");
   nir_variable *sink = nir_variable_create(b.shader,nir_var_shader_temp,glsl_int_type(),"sink");
   nir_variable *after = nir_variable_create(b.shader,nir_var_shader_temp,glsl_int_type(),"after");
   nir_store_deref_with_access(&b,nir_build_deref_var(&b,original),nir_imm_int(&b,718),1,ACCESS_VOLATILE);
   for(unsigned i=0;i<n;++i) {
      if((kind==1 || kind==2) && i==src)
         nir_copy_deref(&b,elem(&b,v,i),nir_build_deref_var(&b,original));
      else
         nir_store_array_var_imm(&b,v,i,nir_imm_int(&b,100+i),1);
   }
   nir_if *branch=NULL;
   if(kind==3)
      branch=nir_push_if(&b,nir_ieq_imm(&b,nir_load_local_invocation_index(&b),0));
   nir_copy_deref(&b,elem(&b,v,n),elem(&b,v,src));
   if(kind==2) nir_store_var(&b,original,nir_imm_int(&b,12345),1);
   nir_store_var(&b,sink,nir_load_array_var_imm(&b,v,n),1);
   if(branch) {
      nir_pop_if(&b,branch);
      nir_store_var(&b,after,nir_load_array_var_imm(&b,v,src),1);
   }
   nir_opt_copy_prop_vars(b.shader);
   expect(&b,sink,100+src,kind==1 ? original : (kind==2 ? v : NULL));
   if(branch) expect(&b,after,100+src,NULL);
   ralloc_free(b.shader);
}
int main(int argc, char **argv) {
   glsl_type_singleton_init_or_ref();
   unsigned cases=0;
   const unsigned sizes[]={255,256,384,512,1024};
   const unsigned distances[]={1,2,127,128,129,130,254,255};
   for(unsigned mode=0;mode<(argc == 1 ? 1 : 2);mode++)
    for(unsigned k=0;k<4;k++)
      for(unsigned i=0;i<5;i++)
         for(unsigned j=0;j<8;j++) {
            test(sizes[i],sizes[i]-distances[j],k,mode!=0);
            ++cases;
         }
   glsl_type_singleton_decref();
   printf("PASS %u same-variable copy checks (SSA, non-SSA, source invalidation, branch clones)\n",cases);
}
