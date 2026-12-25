use metal2vulkan::inline_and_forward_object_fields;

const WRAPPED: &str = r#"
%Handle = type { ptr addrspace(1) }
%Env = type { ptr }
declare void @sample(ptr addrspace(1))
define void @draw(ptr addrspace(1) %texture) {
entry:
  %box = alloca %Handle, align 8
  %env = alloca %Env, align 8
  %h = getelementptr inbounds %Handle, ptr %box, i64 0, i32 0
  store ptr addrspace(1) %texture, ptr %h, align 8
  %slot = getelementptr inbounds %Env, ptr %env, i64 0, i32 0
  store ptr %box, ptr %slot, align 8
  call void @read(ptr %env)
  ret void
}
define internal void @read(ptr %obj) {
entry:
  %a = getelementptr inbounds %Env, ptr %obj, i64 0, i32 0
  %b = load ptr, ptr %a, align 8
  %c = getelementptr inbounds %Handle, ptr %b, i64 0, i32 0
  %d = load ptr addrspace(1), ptr %c, align 8
  call void @sample(ptr addrspace(1) %d)
  ret void
}
"#;
// Minimal metadata for the field pass. The GPU regression compiles a
// complete Metal argument table, including the texture and sampler.
const SHAPE: &str = r#"!air.fragment = !{!0}
!0 = !{!1, !2, !3}
!1 = !{i32 0, !"air.indirect_buffer"}
!2 = !{i32 1, !"air.texture"}
!3 = !{i32 2, !"air.sampler"}
"#;
fn lower(s: &str) -> String {
    let ir = if s.contains("!air.fragment =") { s.to_owned() } else { format!("{s}{SHAPE}") };
    inline_and_forward_object_fields(&ir).unwrap_or(ir)
}
#[test]
fn forward_nested_handles_without_materializing_a_buffer_address() {
    let out = lower(WRAPPED);
    assert!(out.contains("call void @sample(ptr addrspace(1) %texture)"), "{out}");
    assert!(!out.contains("store ptr") && !out.contains("load ptr"), "{out}");
    assert_eq!(out, lower(&out));
}
fn one(store: &str, extra: &str) -> String {
    format!("%Handle = type {{ ptr addrspace(1) }}
declare void @observe(ptr)
define void @main(ptr addrspace(1) %tex, i64 %i) {{
entry:
  %box = alloca %Handle, align 8
  %dst = getelementptr inbounds %Handle, ptr %box, i64 0, i32 0
  {store}
  {extra}
  ret void
}}
")
}
const STORE: &str = "store ptr addrspace(1) %tex, ptr %dst, align 8";
#[test]
fn a_store_without_any_forwarded_load_can_be_dead() {
    assert!(!lower(&one(STORE, "")).contains(STORE));
}
#[test]
fn preserve_escape_alias_dynamic_gep_and_observable_reads() {
    for use_site in [
        "call void @observe(ptr %box)",
        "call void @observe(ptr %dst)",
        "%p = bitcast ptr %box to ptr\n  call void @observe(ptr %p) ; @llvm.lifetime.end.p0",
        "%v = load volatile ptr addrspace(1), ptr %dst, align 8",
        "%v = load i64, ptr %dst, align 8",
        "%a = getelementptr inbounds %Handle, ptr %box, i64 %i, i32 0\n  call void @observe(ptr %a)",
        "%p = ptrtoint ptr %dst to i64",
    ] {
        let out = lower(&one(STORE, use_site));
        assert!(out.contains(STORE), "removed live store for {use_site}: {out}");
    }
}
#[test]
fn preserve_volatile_and_atomic_stores() {
    for s in [
        "store volatile ptr addrspace(1) %tex, ptr %dst, align 8",
        "store atomic ptr addrspace(1) %tex, ptr %dst monotonic, align 8",
    ] {
        assert!(lower(&one(s, "")).contains(s));
    }
}

#[test]
fn unrelated_stages_and_direct_buffers_keep_the_original_store_path() {
    for shape in [
        SHAPE.replace("air.fragment", "air.kernel"),
        SHAPE.replace("air.fragment", "air.vertex"),
        SHAPE.replace("air.indirect_buffer", "air.buffer"),
        SHAPE.replace("air.sampler", "air.buffer"),
        SHAPE.replace("air.texture", "air.buffer"),
    ] {
        let ir = format!("{}{shape}", one(STORE, ""));
        let out = inline_and_forward_object_fields(&ir).unwrap_or(ir);
        assert!(out.contains(STORE));
    }
}
