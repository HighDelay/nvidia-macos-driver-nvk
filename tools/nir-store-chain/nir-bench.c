/*
 * Standalone NIR pass timings. Each sample builds a distinct store chain
 * first, outside the timed section. No Vulkan or pipeline cache is used.
 */
#include "nir.h"
#include "nir_builder.h"
#include <time.h>
#include <stdlib.h>
#include <stdio.h>
#define REQUIRE(x) do { if (!(x)) { fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#x); exit(1); } } while (0)
static const nir_shader_compiler_options opts = { 0 };
static unsigned count(nir_builder *b, nir_intrinsic_op op) {
   unsigned r = 0;
   nir_foreach_block(block, b->impl)
      nir_foreach_instr(ins, block)
         if (ins->type == nir_instr_type_intrinsic && nir_instr_as_intrinsic(ins)->intrinsic == op) ++r;
   return r;
}
static nir_variable *fill(nir_builder *b, unsigned n, bool shared) {
   const glsl_type *arr = glsl_array_type(glsl_int_type(), n, 0);
   nir_variable *v = shared ? nir_variable_create(b->shader, nir_var_mem_shared, arr, "shared")
                            : nir_local_variable_create(b->impl, arr, "local");
   for (unsigned i=0; i<n; ++i)
      nir_store_array_var_imm(b,v,i,nir_imm_int(b, (int)i + 100),1);
   return v;
}
static unsigned elements(nir_builder *b, unsigned n, bool overwrite) {
   unsigned char *seen=calloc(n,sizeof(*seen));
   REQUIRE(seen);
   unsigned found=0;
   nir_foreach_block(block,b->impl) {
      nir_foreach_instr(ins,block) {
         if (ins->type != nir_instr_type_intrinsic) continue;
         nir_intrinsic_instr *it=nir_instr_as_intrinsic(ins);
         if (it->intrinsic != nir_intrinsic_store_deref) continue;
         nir_deref_instr *d=nir_src_as_deref(it->src[0]);
         REQUIRE(d->deref_type == nir_deref_type_array && nir_src_is_const(d->arr.index));
         unsigned idx=nir_src_as_uint(d->arr.index);
         REQUIRE(idx<n && !seen[idx] && nir_src_is_const(it->src[1]));
         REQUIRE(nir_src_as_uint(it->src[1]) == (overwrite && idx==n-1 ? 90000u : idx+100u));
         seen[idx]=1;
         ++found;
      }
   }
   free(seen);
   return found;
}
static void checks(unsigned n) {
   nir_builder b = nir_builder_init_simple_shader(MESA_SHADER_COMPUTE,&opts,"near overwrite");
   nir_variable *v = fill(&b,n,false);
   nir_store_array_var_imm(&b,v,n-1,nir_imm_int(&b,90000),1);
   REQUIRE(nir_opt_dead_write_vars(b.shader));
   REQUIRE(elements(&b,n,true)==n);
   ralloc_free(b.shader);

   b = nir_builder_init_simple_shader(MESA_SHADER_COMPUTE,&opts,"indirect write alias");
   v = fill(&b,n,false);
   nir_load_array_var_imm(&b,v,n-1);
   nir_store_array_var(&b,v,nir_load_local_invocation_index(&b),nir_imm_int(&b,987),1);
   nir_load_array_var_imm(&b,v,n-1);
   REQUIRE(nir_opt_copy_prop_vars(b.shader));
   REQUIRE(count(&b,nir_intrinsic_load_deref)==1);
   REQUIRE(count(&b,nir_intrinsic_store_deref)==n+1);
   ralloc_free(b.shader);

   b = nir_builder_init_simple_shader(MESA_SHADER_COMPUTE,&opts,"volatile alias");
   v = fill(&b,n,false);
   nir_store_deref_with_access(&b,nir_build_deref_array_imm(&b,nir_build_deref_var(&b,v),n-1),
                               nir_imm_int(&b,12),1,ACCESS_VOLATILE);
   nir_load_array_var_imm(&b,v,n-1);
   nir_opt_copy_prop_vars(b.shader);
   nir_opt_dead_write_vars(b.shader);
   REQUIRE(count(&b,nir_intrinsic_load_deref)==1);
   REQUIRE(count(&b,nir_intrinsic_store_deref)==n+1);
   ralloc_free(b.shader);

   b = nir_builder_init_simple_shader(MESA_SHADER_COMPUTE,&opts,"release and indirect read");
   v = fill(&b,n,true);
   nir_def *dynamic = nir_load_local_invocation_index(&b);
   nir_scoped_memory_barrier(&b,SCOPE_WORKGROUP,NIR_MEMORY_RELEASE,nir_var_mem_shared);
   nir_load_array_var(&b,v,dynamic);
   nir_scoped_memory_barrier(&b,SCOPE_WORKGROUP,NIR_MEMORY_RELEASE,nir_var_mem_shared);
   nir_store_array_var_imm(&b,v,n-1,nir_imm_int(&b,77),1);
   nir_load_array_var(&b,v,dynamic);
   nir_opt_dead_write_vars(b.shader);
   REQUIRE(count(&b,nir_intrinsic_store_deref)==n+1);
   REQUIRE(count(&b,nir_intrinsic_load_deref)==2);
   ralloc_free(b.shader);

   b = nir_builder_init_simple_shader(MESA_SHADER_VERTEX,&opts,"other stages");
   v = fill(&b,n,false);
   nir_store_array_var_imm(&b,v,0,nir_imm_int(&b,9),1);
   nir_load_array_var_imm(&b,v,1);
   REQUIRE(nir_opt_dead_write_vars(b.shader));
   REQUIRE(nir_opt_copy_prop_vars(b.shader));
   REQUIRE(count(&b,nir_intrinsic_store_deref)==n);
   REQUIRE(count(&b,nir_intrinsic_load_deref)==0);
   ralloc_free(b.shader);
}
static double ms(void) {
   struct timespec ts;
   REQUIRE(clock_gettime(CLOCK_MONOTONIC,&ts)==0);
   return ts.tv_sec*1000. + ts.tv_nsec/1e6;
}
static void timed(unsigned n, unsigned trial) {
   nir_builder b=nir_builder_init_simple_shader(MESA_SHADER_COMPUTE,&opts,"independent array stores");
   fill(&b,n,false);
   double a=ms();
   bool changed=nir_opt_dead_write_vars(b.shader);
   double z=ms();
   REQUIRE(!changed && elements(&b,n,false)==n);
   double h=ms();
   changed=nir_opt_copy_prop_vars(b.shader);
   double j=ms();
   REQUIRE(!changed && elements(&b,n,false)==n);
   printf("%u,%u,%.5f,%.5f,%.5f\n",n,trial,z-a,j-h,(z-a)+(j-h));
   fflush(stdout);
   ralloc_free(b.shader);
}
int main(void) {
   glsl_type_singleton_init_or_ref();
   const unsigned sizes[]={32,128,255,256,257,383,384,385,512,1024};
   for (unsigned i=0;i<sizeof(sizes)/sizeof(*sizes);++i) checks(sizes[i]);
   fprintf(stderr,"PASS 50 checks: local overwrite, dynamic alias, volatile, release, vertex; 10 sizes.\n");
   printf("stores,trial,dead_write_ms,copy_prop_ms,combined_ms\n");
   for(unsigned n=128; n<=8192; n*=2)
      for(unsigned t=1; t<=3; ++t) timed(n,t);
   glsl_type_singleton_decref();
   return 0;
}
