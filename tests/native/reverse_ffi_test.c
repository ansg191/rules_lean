// A C program that embeds Lean: it initializes the Lean runtime and the `Export` module,
// then calls functions Lean exports with @[export]. Exits non-zero if any result is wrong.
#include <stdio.h>
#include <string.h>

// Generated from Export.lean: its @[export] functions and initialize_Export.
#include "Export.h"

static int failures = 0;

static void check(const char* name, int passed) {
    printf("%s %s\n", passed ? "PASS" : "FAIL", name);
    if (!passed) failures++;
}

int main(void) {
    lean_initialize_runtime_module();
    lean_object* res = initialize_Export(1 /* builtin */);
    if (!lean_io_result_is_ok(res)) {
        lean_io_result_show_error(res);
        lean_dec_ref(res);
        return 1;
    }
    lean_dec_ref(res);
    lean_io_mark_end_initialization();

    check("fib(10) == 55", rules_lean_test_fib(10) == 55);

    // Lean takes ownership of the argument and returns an owned string.
    lean_object* greeting = rules_lean_test_greet(lean_mk_string("C"));
    check("greet", strcmp(lean_string_cstr(greeting), "Hello, C, from Lean!") == 0);
    lean_dec_ref(greeting);

    check("count_words (Std.HashMap)",
          rules_lean_test_count_words(lean_mk_string("a b  a c b a")) == 3);

    check("initializer ran", rules_lean_test_magic(lean_box(0)) == 42);

    return failures == 0 ? 0 : 1;
}
