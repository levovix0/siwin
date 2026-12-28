# Project structure

Look for packages in ./nim.cfg and in ./deps/ (this repo uses atlas for package management).
Some packages may be developed in parrallel with this, paths to them are defined after "end Atlas config section" in ./nim.cfg

When creating temporary files or folders (such as tests), prefix them with "local_", it's automatically gitignored.


# How to write code

Programming is an iterative process. The program must be written with this priorities:
1. The program must work.
2. The program must work good (meaning stable and consistent for the use cases)
3. The program must be open for modification and extension.
4. The program must work fast (optimization).
5. The program must be small (optimization for size).

Do not try to write the whole programm/function/algorithm at once. Use iterative test-based process.
Solve a problem then it comes. Solve a problem one at a time. Do not looup more than 2 steps into the future.

For complex algorithms, first assume best case scenarios, then think of and handle the edge cases.

Do not overcomplicate the code. If something is not needed now, do not implement it.

If some input argument invariant can be assumed based on common sense and library usage, do not even bother to check it.
If it is a common source of errors, assert it.

Nim identifiers are style-insensitive, meaning f_O_o == foO, but Foo != foo.
Sincce new versions of compiler will likely be not style-insencitive, use identifiers as the were declared, and notify the user if there are declaration/use style mistmatch in this or other libraries

When looking for unused imports, call the Nim compiler.

Code should be self-descriptive. Don't write comments unless necessary.
Writing comments is like adding another language to the codebase, language that has no compiler and no automatic checks.
Comments often become out of date without noticing. Remove outdated comments.
Never auto-wrap sentences in comments, always write one line per paragraph.


# How to test

There are kinds of tests:
1. Visual tests (prefix "v_") - the main kind of tests that user sees and checks.
2. Integration tests (prefix "t_") - checks for API compatibility, which run on CI. Never create theese tests unprompted.
3. Unit tests (when isMainModule:) - tests for the module. Never create theese tests unprompted.
4. Automatic tests (prefix "local_") - tests that arents create while they work. This tests are gitignored and become outdated quickly. Fell free to write theese.

If an automatic test reqires any unexported symbol, use `import xxx {.all.}` and/or `import std/importutils` `privateAccess TypeXxx`.
