#include "nir.h"
#include "nir_builder.h"
#include <stdio.h>
static const nir_shader_compiler_options opts = { 0 };
int main(void) {
 glsl_type_singleton_init_or_ref();
 nir_builder b = nir_builder_init_simple_shader(MESA_SHADER_COMPUTE,&opts,"cross mode");
 nir_variable *v=nir_variable_create(b.shader,nir_var_shader_temp,glsl_array_type(glsl_int_type(),512,0),"array");
 nir_variable *t=nir_local_variable_create(b.impl,glsl_int_type(),"snapshot");
 nir_variable *sink=nir_variable_create(b.shader,nir_var_shader_temp,glsl_int_type(),"sink");
 for (int i=0;i<512;++i)
    nir_store_array_var_imm(&b,v,i,nir_imm_int(&b,i+27),1);
 nir_copy_deref(&b,nir_build_deref_var(&b,t),nir_build_deref_array_imm(&b,nir_build_deref_var(&b,v),0));
 nir_store_array_var_imm(&b,v,0,nir_imm_int(&b,12345),1);
 nir_store_var(&b,sink,nir_load_var(&b,t),1);
 nir_opt_copy_prop_vars(b.shader);
 int found=0;
 nir_foreach_block(block,b.impl) {
   nir_foreach_instr(ins,block) {
    if (ins->type != nir_instr_type_intrinsic) continue;
    nir_intrinsic_instr *it=nir_instr_as_intrinsic(ins);
    if(it->intrinsic != nir_intrinsic_store_deref || nir_deref_instr_get_variable(nir_src_as_deref(it->src[0]))!=sink) continue;
    if (nir_src_is_const(it->src[1])) {
      printf("constant %llu\n",(unsigned long long)nir_src_as_uint(it->src[1]));
      found=nir_src_as_uint(it->src[1])==27;
    } else {
      nir_intrinsic_instr *load=nir_instr_as_intrinsic(nir_def_instr(it->src[1].ssa));
      nir_variable *loaded=nir_deref_instr_get_variable(nir_src_as_deref(load->src[0]));
      printf("load from %s\n",loaded->name);
      found=loaded==t;
    }
   }
 }
 ralloc_free(b.shader);
 glsl_type_singleton_decref();
 return !found;
}
