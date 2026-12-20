#include <stdint.h>
#include <mono/metadata/assembly.h>
#include <mono/metadata/class.h>
#include <mono/metadata/object.h>

extern int initialize_runtime(void);
extern void __wasm_call_ctors(void);

__attribute__((export_name("benchmark"))) int32_t benchmark(void) {
    static MonoMethod *method;
    if (method == 0) {
        __wasm_call_ctors();
        if (initialize_runtime() != 0) __builtin_trap();
        MonoAssembly *assembly = mono_assembly_open("managed/BasinDispatch.dll", 0);
        if (assembly == 0) __builtin_trap();
        MonoImage *image = mono_assembly_get_image(assembly);
        MonoClass *klass = mono_class_from_name(image, "", "BasinDispatch");
        if (klass == 0) __builtin_trap();
        method = mono_class_get_method_from_name(klass, "Reconcile", 0);
        if (method == 0) __builtin_trap();
    }
    MonoObject *exception = 0;
    MonoObject *result = mono_runtime_invoke(method, 0, 0, &exception);
    if (exception != 0 || result == 0) __builtin_trap();
    return *(int32_t *)mono_object_unbox(result);
}
