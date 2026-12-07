# ooRexx/Python — design

How the bridge is built and why. The code comments refer to the sections of
this document by name (for example "docs/design.md, *Values*").
What the bridge does, for those who use it, is in the books of
[`books/`](books): *ooRexx and Python: Reference* and *Cookbook*.

The model is [BSF4ooRexx](https://sourceforge.net/projects/bsf4oorexx/),
Rony G. Flatscher's bridge between ooRexx and Java, and its sister in the
[ooRexx/WASM](https://github.com/JosepMariaBlasco/oorexxwasm) project, the
`.JSObject` bridge to JavaScript: proxies by reference, case-insensitive names
with an exact form, values converted only when they are simple. Where this
bridge departs from them, the reason is given.

## Shape

Two directions, which nest freely on any thread (Rexx calls Python, which
calls back a Rexx object, which calls Python again):

- **ooRexx → Python**: an ooRexx extension package, `python.cls`, gives Rexx
  `.py` (Python's builtins plus a few helpers) and `.PyObject` proxies.
- **Python → ooRexx**: a Python extension module, `oorexx`, creates ooRexx
  interpreter instances (`oorexx.Interpreter`), runs Rexx code, and gives
  Python `oorexx.RexxObject` proxies. Python callables can be ooRexx
  `ADDRESS` environments.

Only public APIs are used on both sides: Python's Stable ABI and ooRexx's
native API (`oorexxapi.h`). The interpreter needs no change: the bridge is an
extension package like rxsock or BSF4ooRexx.

### Two libraries

- `oorexx.abi3.so` is the whole bridge: both directions, the proxies, the
  locks, `ADDRESS`. It exports `PyInit_oorexx` and is not linked against
  libpython, as every extension module. One copy of the code and of the
  shared state, which nesting needs.
- `librexxpython.so` is the ooRexx native package that `python.cls`
  requires (`::requires "rexxpython" LIBRARY`), a few dozen lines. If Python
  is already in the process (a Python program running Rexx code that
  requires `python.cls`), it uses it. Otherwise it finds a Python (see *Who
  starts whom*), loads its libpython with `RTLD_GLOBAL`, then
  `oorexx.abi3.so`, and hands ooRexx the bridge's package.

One file cannot do both: Python wants `oorexx.abi3.so` with `PyInit_oorexx`,
ooRexx looks for `lib<name>.so`; and libpython must be loaded globally before
the bridge's `Py*` references are bound (otherwise it fails at once, or works
until a distribution links with `-z now`).

## Python versions

The bridge is compiled once, with `Py_LIMITED_API=0x03090000` against the
3.9 headers, and uses only the **Stable ABI** (PEP 384, PEP 652). The same
binary loads into every CPython from 3.9 up, with no virtual environments and
no per-version builds; the tests run that one build with 3.9, 3.10, 3.11,
3.12, 3.13, 3.14 and 3.15. Any use of an API outside the Stable ABI would be a design
change.

What it costs: no object internals or fast macros (`PyTuple_GET_ITEM`), no
`PyConfig` (Python is configured through `PYTHONHOME` and `PYTHONPATH`
before `Py_InitializeEx`), and no `PyObject_GetBuffer` before 3.11 (numpy
data goes through ordinary calls such as `tobytes()`). A bridge needs none of
those.

Free-threaded CPython (3.13t, 3.14t, 3.15t) is not supported. Its builds
refuse extensions built for `abi3`, as the bridge is. Python 3.15 adds a
Stable ABI for them, `abi3t` (PEP 803), but supporting it would mean a second
build with 3.15 as its minimum, opaque `PyObject`s, the module initialized
through `PyModExport`, and, above all, new locking: the bridge relies on the
GIL (*Threads and locks*), and `abi3t` only makes an extension loadable
without it, not safe. Not planned.

## Platforms

Linux x86_64, macOS (arm64 and x86_64) and Windows x64, all built and tested by CI
with the same scripts (on Windows, in Git Bash with MSVC). The
platform-dependent parts (finding and loading Python's library, file names,
paths) are kept apart, in the loader and `scripts/platform.sh`.

- **macOS:** the ooRexx package is `librexxpython.dylib`, the library path
  variable `DYLD_LIBRARY_PATH`, which macOS drops when it starts a protected
  program such as `/bin/sh`: a command run through a shell must set it
  itself. The bridge leaves its Python symbols to be bound at load time.
- **Windows:** the bridge is `oorexx.pyd` (linked against `python3.dll`, the
  Stable ABI's), the package `rexxpython.dll`, found on the `PATH`. When Rexx
  starts, the loader loads `python3X.dll` and `python3.dll` from the chosen
  Python's home before the bridge. Python (3.8 and later) loads an extension
  module's DLLs without searching the `PATH`, so the bridge delay-loads
  `rexx.dll` and finds it, when it is imported, in its own folder (where
  `install.rex` puts it), in `OOREXX_HOME\bin` or on the `PATH`. `rexx_path` is separated by `;`.
  ooRexx ends the process in `RexxCreateInterpreter` when `rexx.dll` was
  loaded by its full path and its folder is not on the `PATH` (found by the
  ooRexx bridge for .NET), so the bridge then adds that folder to the end of
  the process's `PATH`.

## Installation

The release zip works where it is unzipped, with the library path,
`REXX_PATH` and `PYTHONPATH` pointing at it, or installed by `install.rex`
(`rexx install` in that folder) into the ooRexx that runs it, with no
variables at all. Installing means putting the three files where each side
already looks, keeping them together: the loader finds the bridge next to
itself, and the bridge loads `python.cls` from its own folder.

- **Windows:** all three in the folder of `rexx.exe` and `rexx.dll`. That
  folder is on the `PATH` (`::requires` finds `python.cls`), Windows looks
  for a program's DLLs there (ooRexx finds `rexxpython.dll`), and the bridge
  finds `rexx.dll` next to itself.
- **Linux and macOS:** ooRexx keeps its `.cls` files in `bin` and its
  libraries in `lib` (it looks for a package's library in `bin/../lib`), so
  the three files go into `lib/oorexxpython/`, with symbolic links
  `lib/librexxpython.so` (`.dylib`) and `bin/python.cls`. The loader and
  the bridge resolve their own folder through the link (`realpath`). The
  bridge carries a run path `$ORIGIN/..` (`@loader_path/..`), so a Python
  that imports it loads the ooRexx it is installed in, not another one the
  system may have.
- **Python:** a file `oorexxpython.pth` in the Python's site-packages (or
  user site-packages) with the folder's path, so `import oorexx` finds the
  bridge. Nothing is copied into Python, any version from 3.9 takes it, and
  each Python that should see the bridge gets its own `.pth`.

- **The uninstaller and the samples:** `install.rex` copies itself next to
  `rexx` as `oorexxpython-uninstall.rex`, which uninstalls by default (it
  knows itself by its name), and the samples into ooRexx's samples folder,
  under `python` (beside `rexx.exe` on Windows, beside `bin/` in the
  portable builds, `share/ooRexx/samples` in the Linux packages). So the
  unzipped folder can be deleted once installed.

- **The Python that Rexx programs use:** recorded as `python = EXE` in
  `oorexxpython.cfg`, in that same folder: `--rexx-python`, else the one an
  earlier install recorded (if it still exists), else the first `--python`
  (its `sys.executable`). The loader reads it when `ORX_PYTHON` is not set
  (*Who starts whom*). Without it, a Python that is not on the `PATH` could
  not be used from Rexx without a variable, and on Windows that is the
  usual case: python.org's installer does not add Python to the `PATH` by
  default, and `python` may then be Windows' alias that opens the Store.

- **Windows installer:** `dist/windows/oorexxpython.nsi` (NSIS), built from
  the Windows zip and the books by `scripts/windows-installer.sh`. It is a
  wrapper around `install.rex`, so the installation is the same on every
  platform: it finds ooRexx (the registry key of ooRexx's own installer, or
  a folder the user picks), the Pythons registered as PEP 514 says (HKCU and
  HKLM, every company: python.org's, uv's), runs `install.rex` with the
  chosen ones, and adds what a Windows user expects and `install.rex` does
  not: the books in ooRexx's `doc` folder, shortcuts in ooRexx's Start menu
  folder, an entry in Settings > Apps, and an uninstaller that runs
  `oorexxpython-uninstall.rex` first.

What was installed is listed in `oorexxpython-installed.txt` in that folder;
`rexx oorexxpython-uninstall` (or `rexx install uninstall`) removes exactly
what it lists, the uninstaller last. The ooRexx is the one
running `install.rex` (`.RexxInfo~executable`, `.RexxInfo~libraryPath`), so a
portable ooRexx is installed into in the same way as a system one.

## ooRexx → Python

```rexx
np  = .py~import("numpy")
a   = np~array((1, 2, 3))
say np~mean(a)                                   -- 2.0
plt = .py~import("matplotlib.pyplot")
plt~plot(a, .py~kw("color", "red"))
plt~savefig("plot.png")

::requires "python.cls"
```

### The .py object

Everything on `.py` is Python's builtin of the same name, unchanged
(`.py~len(x)`, `.py~range(10)`, `.py~list(x)` is `list(x)`), except the
bridge's helpers: `import` (with an optional type, `"string"`: see
*Values*), `box`, `kw`, `main`, `eval`, `exec`, `extend` (*Subclassing*), `raise` (*Exceptions*), `redirectTo` (*Standard streams*), and
`decimal` (`decimal.Decimal`). `.py~str`, `~int`, `~float` are the builtins
too; the only difference from calling them through any other route is that
the result stays a `.PyObject` instead of coming back as a Rexx string
(see *Values*).

To build a list or tuple from items, pass a Rexx Array, which goes to Python
as a list: `.py~list((1, 2))` is `[1, 2]`,
`.py~tuple(("Rexx", 1979))` is `('Rexx', 1979)`.

The routines `py.import`, `py.box` and `py.kw` echo BSF4ooRexx's
`bsf.import`; `.py~redirectTo` and `py.redirectTo` its `bsf.redirectTo`
(see *Standard streams*).

### Names

ooRexx uppercases every message name, quoted ones too, so the bridge
resolves names case-insensitively against the object's attributes (cached
per type), as `.JSObject` does: one match is it; with two or more, the one
starting in lowercase wins if it is unique (numpy 1.x's `nan` / `NaN` /
`NAN` → `nan`); otherwise the error names the candidates.

Exact forms, for ambiguous names and names that do not exist yet:
`o~getattr("name")`, `o~setattr("name", v)`, `o~invoke("name", args...)`.
`.JSObject` uses `o["name"]` for the exact property, but in Python `[]` must
be `__getitem__` (dicts, lists, numpy indexing), so the exact forms take
Python's own names, which no ordinary Python object hides.

One consequence no rule can avoid: `logging~INFO` finds the function
`logging.info` (the lowercase candidate wins), not the constant, and calls
it (see *Messages, items, iteration*), which fails for want of a message;
the constant is `logging~getattr("INFO")`.

### Messages, items, iteration

- `o~name(args...)` gets the attribute and calls it; `o~name` without
  arguments calls it only if it is a function or method (classes and modules
  come back as objects); `o~name = v` sets an existing attribute;
  `o~new(args...)` is `o(args...)`.
- `o[k]` is `o.__getitem__(k)`, `o[k] = v` is `__setitem__`; `o[i, j]` is
  `o[(i, j)]`. Indexes are Python's (0-based): it is Python's object.
  During `o[k] = v` the bridge holds a reference to `o` of its own, as a
  Python caller's frame does: pandas looks at `sys.getrefcount(self)` to
  detect chained assignment, and with only the proxy's reference took `df`
  for a temporary (pandas 2 warned; pandas 3 failed looking for the caller's
  frame).
- Slices are Python's `slice` objects: `o[.py~slice(a, b)]` is `o[a:b]`,
  `.py~slice(a, b, c)` is `a:b:c`, and `.nil` leaves a part out
  (`.py~slice(-3, .nil)` is `-3:`). No syntax of its own: `o[i, j]` must stay
  the tuple numpy needs (`m[.py~slice(0, 2), 1]` is `m[0:2, 1]`).
- `do x over o` iterates `iter(o)`; `say o` shows `str(o)`.
- `o~makeArrayProxy` is a `.PyArrayProxy`: the sequence `o` as a Rexx
  Array, counting from 1 (BSF4ooRexx's `BSF_Array_Reference`): `[]`, `at`,
  `[]=`, `put` (at `items + 1`, an append), `items`, `size`, `append`,
  `remove`, `hasIndex`, `first`, `last`, `makeArray`, `supplier`. Written in
  Rexx on top of the `.PyObject` (`len`, `o[i - 1]`, `append`, `pop`): it
  copies nothing, so changes go both ways. `o[i]` itself stays Python's, from
  0: Python's indexing is more than positions (keys, tuples, slices, masks,
  negative positions), and one object has one rule.
- `copy`, `send`, `start` and `run`, which ooRexx's Object already
  understands, go to the Python object when it has an attribute of that name,
  and to Object's method otherwise; so does `request` with no arguments
  (Object's needs one): a `socketserver` or `http.server` handler's
  `self~request`.

### Operators

Rexx operators on a `.PyObject` (`a + b`, `-a`, `a < b`...) are Python's.
`==` (strict equality) is Python's `is`; `=` is Python's `==`. `hashCode`
is consistent with `==`, so `.PyObject`s work as keys of Rexx collections.

### Values

From Python to Rexx: `str`, `int`, `float`, `bytes` and `None` (`.nil`)
come back as Rexx strings, `bool` as `.LogicalWrapper~true` / `~false` (see
*Booleans*); everything else as a `.PyObject`,
by reference. numpy scalars (`np.float64`, `np.int64`...) are converted with
`item()`, subclasses of `int` give their int value. A float is written as
a Rexx number, as the ooRexx bridges for .NET, Lua and JavaScript write
theirs: its shortest digits (those of `repr`) placed as ooRexx writes `x +
0` under `NUMERIC DIGITS 17`, that is, plainly unless the integer part needs
more than 17 places or the decimals more than 34 (`10000000000000000.0`,
`0.0000001`, `0.30000000000000004`), otherwise in scientific form with an
uppercase `E` and a signed exponent (`1E+17`, `1E-35`, `5E-324`); a whole
number written plainly keeps a `.0` (`1.0`, `100.0`), so that it goes back
to Python as a float, since the number rule tells a float by its point (the
bridges whose host does not tell integers from floats by the text write
`1`); `-0.0` is kept; NaN and the infinities are ooRexx's own spellings,
`nan`, `+infinity`, `-infinity` (what ooRexx writes for a double, and reads;
not Rexx numbers). Every such text reads back as the same float through
`.py~float(x)` or `.py~box("float", x)` (which also read Python's `NaN`,
`Infinity`, `inf`); the number rule takes Rexx numbers only, so the three
non-numbers go as `str`, and the explicit form is their way back.
Until 0.1.0-preview.13 a float was its `repr` (`1e+16`, `1e-07`, `inf`).
The Python objects of Rexx classes that extend Python classes are
the exception: they come as their Rexx objects, whatever their base (see
*Subclassing*).

From Rexx to Python, a Rexx string becomes:

- a canonical integer (`0`, `42`, `-7`: no leading zeros, blanks or `+`) →
  `int` (exact: Python ints are arbitrary precision);
- any other valid Rexx number with a decimal point or an exponent (`3.14`,
  `-0.5`, `1E3`) → `float`, rounded to the nearest double as any `float` is
  (`3.14159265358979323846264` is `3.141592653589793`; `.py~decimal(x)`
  keeps every digit). `-0.0` is the float `-0.0` (and `-0`, a canonical
  integer, the int `0`). The exception is a number that the float would
  turn into a value of another kind: when it overflows (`1E999`, `-1E999`:
  `inf`) or underflows to zero while it is not zero (`1E-999`), it goes as
  `decimal.Decimal`, exact, and comes back to Rexx as a `.PyObject`, as
  `.py~decimal` does (until 0.1.0-preview.13: `inf` and `0.0`, silently);
- anything else (`"007"`, `" 5"`, `"+5"`, text) → `str`.

Rexx Arrays go as `list`s (copies), each item under the same rule; an empty
slot as `None`, so the list keeps the Array's size. A multi-dimensional Array
goes as lists nested by dimension, the first outermost (`m[i, j]` is
`m[i-1][j-1]`; numpy makes a 2-D array of it), not flattened: its shape is
information (until 0.1.0-preview.13 it was flattened silently). The ooRexx
bridges for JavaScript and Lua do the same, and .NET's makes an array of the
same rank. The copy has the structure of the original: while one value is
converted, an Array met again is the list already made for it, so an Array
that contains itself is a list that contains itself (`a~append(a)`: `x[2] is
x`), Arrays that contain each other keep the cycle, and an Array that appears
twice (`.array~of(x, x)`) is one list; each conversion starts afresh (`f(x,
x)` gets two lists). Arrays nested more than 1000 deep are an error
(`ValueError`, SYNTAX 98.900 in Rexx), since the copy recurses (until
0.1.0-preview.13 a cycle crashed the process). The way back is not symmetric: a list of lists comes to Rexx as a
`.PyObject`, as any list. A
`.LogicalWrapper` goes as a `bool` (see *Booleans*).

### Booleans

In Rexx, `.true` and `.false` are the strings `"1"` and `"0"`: nothing tells
`.false` from `0`, so a Rexx program cannot hand a real boolean to Python as
a value. ooRexx itself has a class for that since 5.3.0 r13278,
`.LogicalWrapper`, from `logicalwrapper.cls` (in ooRexx's `bin/`; RFE #880,
which grew out of the class the ooRexx bridges shared, `.Boolean`): two
instances, `.LogicalWrapper~true` and `~false`, that are `"1"` and `"0"` in
every Rexx context (`IF`, operators, `DATATYPE`, string methods, stem and
collection indexes) and answer `isA(.LogicalWrapper)`. JSON's and YAML's
booleans (`JSONBoolean` in `json.cls`, `YamlBoolean` in `yaml.cls`) are its
subclasses, each with two instances of its own. Every ooRexx bridge (for
Python, .NET, Lua and JavaScript) uses it. Several interpreter instances in
one process see one class, since ooRexx shares a package loaded from the
same file (measured: `isA(.LogicalWrapper)` holds in either instance for
values made in the other, JSON's included).

- Python's `True` and `False` come to Rexx as `.LogicalWrapper~true` and
  `~false` (until 0.1.0-preview.13: the strings `1` and `0`). Rexx
  programs see no difference, and a bool that goes through Rexx and back is a bool.
- Any Rexx object with `isA(.LogicalWrapper)` goes to Python as a `bool`,
  also to a module imported as `"string"`; that includes JSON's and YAML's
  (`.json~new~fromJSON("[true]")` is `[True]`), which come back as
  `.LogicalWrapper~true`, not as themselves. `.true` and `.false` are still
  the strings `1` and `0`: the number rule, and the `bool` annotation below.
- `python.cls` requires `logicalwrapper.cls`. The class is not in
  `.environment`, so Rexx code that names it, a program or the code Python
  runs (`oorexx.Interpreter`), needs its own `::requires
  "logicalwrapper.cls"`; the values themselves need nothing.
- Development builds after 0.1.0-preview.13 installed a `boolean.cls` (the
  bridges' `.Boolean`, into ooRexx's `bin/`); `install.rex` now removes it, or, while another
  bridge's package (`net.cls`, `lua.cls`, `js.cls`) is left in `bin/`, turns
  our link into a plain copy.

One exception, by reflection: a `1` or `0` passed to a parameter annotated
`bool` (also `bool | None`, `Optional[bool]`, or a name the function's
module binds to `bool`) goes as `True` or `False`. `.true` and `.false` are
those strings, and libraries that validate their flags (pandas' `inplace=`)
reject an `int`. A union with anything else does not count (pandas 3.1's
`inplace: bool | lib.NoDefault`, a sentinel for a deprecated flag): the rule
stays the lossless case. Only functions, methods and classes written in Python are
looked at, through `inspect.signature`, cached per function; C functions
have no annotations, and any other annotation, or none, leaves the rule
alone. This is BSF4ooRexx's use of Java signatures, as far as Python
allows: annotations are optional and never enforced (numpy and the
standard library have none), so only this lossless case is taken from
them; `py.box` covers the rest.

This departs from `.JSObject`, which passes strings always: JavaScript
coerces strings to numbers, Python never does (`np.array(["1", "2"]).mean()`
fails, `"2" * 3` is `"222"`), so strings-always would need a wrapper on every
numpy or matplotlib argument. The cost: a number-looking string may arrive as
a number (`d["1"]` is not `d[1]`). `.py~str(x)` forces a string;
`.py~int(x)`, `.py~float(x)`, `.py~decimal(x)` force a type (`decimal` keeps
Rexx's precision); for any type, see *Boxing*. A Rexx number asked for
explicitly as a float (`.py~float(x)` with a Rexx string,
`.py~box("float", x)`, `.py~box("complex", x)`) must fit a double: one that
would become infinite is an `OverflowError` (`1E+999`, `1.8E+308`), one that
is not zero but would become zero a `ValueError` (`1E-999`), both SYNTAX
98.900 in Rexx, with the number in the message. By name, `+infinity`,
`-infinity`, `nan` (and Python's `inf`, `Infinity`, `NaN`) still work;
excess digits still round; a subnormal result (`5E-324`) is a float; a
Python object passed in (a `Decimal` made in Python) keeps Python's own
`float()` (until 0.1.0-preview.13 all of these gave `inf` or `0.0`
silently).

Two alternatives were measured on every sample, and rejected. Strings
always, with a type declared per module at import as the way to get numbers:
even with numpy, pandas and matplotlib declared, 19 of the 31 samples broke
(`math~sqrt(2)`, `datetime~date(2026, 10, 7)`, `random~randint(1, 6)`,
every `o[i]` on a list or tuple), one silently (`self * 9` on an `int`
subclass is the string "9" repeated). Python's type hints (typeshed's stubs,
the packages' own, inline annotations), read per call: they decide where they
ask for one type (`math.sqrt`, `np.linspace`, and `str` for `os.getenv`,
`os.path.join`, `re.compile`), but most of the rest are type variables,
`Any` or unions with `str` (`np.array`, `dict(...)`, `slice`,
`random.seed`'s `int | float | str | ...`), so the same value would go as a
number or as a string depending on how a stub was written, and differently
with another version of the library; reading them took a type checker's
work (aliases, generics, protocols, overloads chosen by the whole call) and
0.1 to 0.5 s per program, on a short program's 0.2 s. A rule the programmer
can apply by looking at the value was preferred to both.

**Modules imported as "string".** `.py~import(name, "string")` marks the
module's `.PyObject` (`pystrings`, an argument of `PyObject`'s `init`), and
every `.PyObject` made from a call, attribute or item of a marked one is
marked too (`RexxSide::strings`). While a marked object converts its
arguments, and the values it stores (`o[k] = v`, `o~x = v`), every Rexx
string goes as a `str` (`argStrings`, set per native method by
`StringsScope`). Keys and positions in `o[k]` keep the rule, as do Rexx
results returned to Python; the `bool` exception stays. `"number"` is the
default, the rule. Scoping by reach rather than by the callee's
`__module__` makes `os~path~join` count as `os` (whose `path` is
`posixpath`).

The same rule applies to Rexx results going to Python (see *Python →
ooRexx*).

### Keyword arguments

ooRexx has no named arguments. A marker object as the last argument carries
them: `plt~plot(x, y, .py~kw("color", "red", "linewidth", 2))`, or
`.py~kw(directory)`. Only the marker is taken as keywords: a trailing
Directory or StringTable stays a positional argument, so there is no silent
ambiguity. Keys go exactly as written; values follow *Values*.

### Boxing

`.py~box(type, value)` (and `py.box`) builds a Python object of a given type
from the Rexx value's text, never through the *Values* rule. Types: `str`,
`int`, `float`, `bool`, `bytes`, `complex`, `decimal`, `fraction`, or a
Python class or function. The argument order is that of BSF4ooRexx's `box`,
so that the related APIs of both bridges take their arguments the same way.

The text of a Rexx object that is not a string (a box's value or type, a
keyword's name in `.py~kw`, the name given to `~invoke`) is what its
`STRING` method answers, sent as a message. Not `ObjectToStringValue`: it
goes through the interpreter's `requestString`, which raises NOSTRING in a
Rexx caller that traps it, as Rexx does when it uses such an object as a
string; the bridge reading a name or a value is not that
(`Basics.testGroup`). Rexx itself using a `.PyObject` as a string (`say
proxy`) does raise NOSTRING when it is trapped: a proxy is not a string.

Converting a value can run user code: a subclass of `.String` is a string,
and its text is what its `MAKESTRING` answers (a `STRING` method of a name,
above). A condition that code raises and does not trap is SYNTAX, the
only one that leaves it (an untrapped USER is ignored there, as in plain
Rexx), and it belongs to the call whose value was being converted, as if
the Rexx code had raised it: in an argument for Python, the Rexx caller gets
it and Python is not called; in what Rexx code that Python called returns,
it is that call's condition, a `RexxError` in Python, and the Rexx caller
below gets it as itself if Python does not catch it. The conversion of a
reply runs in the thread context the bridge attached for the call
(`intoRexx`), so the condition never unwinds Python's frames
(`test_reply_conversion_raises` in `Callbacks.testGroup`). A conversion
stops at the first such condition, as Rexx stops at the first error: the
rest of an Array, the other arguments, a keyword's value are not converted,
so no more user code runs with a condition pending and the caller gets the
first one. The same for the text of a name or a box's value (`textOf`),
whose `STRING` may answer such a string; and keyword arguments whose
`NAMES` or `VALUES` (a subclass of `.PyKwArgs` may override them) are not
Arrays are an error, SYNTAX 98.900
(`test_conversion_stops_at_first_condition`).
A SYNTAX that such code leaves pending goes back to the Rexx caller as it
is (before r13344, ooRexx bug #2132 could let a collection take it while it
propagated, and the bridge raised it again with `RaiseException`).

### Exceptions

A Python exception becomes SYNTAX 98.900 "Python error: Type: message", with
the exception itself, a `.PyObject`, in `condition("O")~additional[2]` and
the traceback, as text, in `additional[3]`. This is BSF4ooRexx's layout
(`[1]` the message, `[2]` the host's exception, `[3]` its traceback), which
the ooRexx bridges for .NET, Lua and JavaScript share. (Until
0.1.0-preview.13 the two were the other way round.) The condition stays
98.900, "execution error", where BSF4ooRexx raises 40.900: a Python call is
not a call to a Rexx routine.

**A Python exception that goes back to Python is raised again as itself**,
not as an `oorexx.RexxError`: Python calls Rexx code (a callback, an
override of a Rexx class that extends a Python class), which calls Python,
which raises; if the Rexx
code does not trap the SYNTAX condition, the caller in Python gets the
original exception, traceback included. Python's protocols depend on it: a
sequence ends with `IndexError`, an iterator with `StopIteration`, a mapping
says "missing" with `KeyError`. Any other Rexx condition is still a
`RexxError`.

**A Rexx condition that goes back to Rexx is raised again as itself**, the
other way round: Rexx calls Python (a function, an ADDRESS environment
written in Python), which calls Rexx code that fails; if Python does not
catch the `RexxError`, the Rexx caller gets the original condition, not
98.900: SYNTAX with its code, `ADDITIONAL` (so its message), `DESCRIPTION`
and `RESULT`, any other condition with its `DESCRIPTION`, `ADDITIONAL`,
`RESULT` and, for an ERROR or a FAILURE, its `RC`. `raiseAgain` raises the
kept condition object itself with `RaiseConditionObject` (RFE #883, r13329),
which raises a copy of it with everything it holds
(`test_rexx_error_description` and `test_error_failure_rc` in
`Callbacks.testGroup`). For a SYNTAX that is safe since r13344: before,
ooRexx bug #2132 let a collection take the copy while the error propagated
(`t72_returned_rexx_objects.py` crashed one run in 15 to 40 on r13329), and
the bridge raised a SYNTAX with `RaiseException` instead. A condition raised
with `RAISE ... RETURN v` (or `EXIT v`) keeps its value, as in plain Rexx:
the caller gets `v` with the condition pending, so untrapped, or under
`CALL ON`, the call is `v`; `v` is also the condition's `RESULT` (since
r13522, ooRexx bug #2174, for every condition and not only SYNTAX). The bridge
keeps the value the Rexx call returned with the condition (`_rexx_value`, by
reference) and returns it after raising the condition (before r13339,
ooRexx bug #2130, a native method that raised a condition with no `RESULT`
lost its own value: Error 91 or 44.1). `SIGNAL ON` traps the condition.
Through an ADDRESS environment written in Python the condition goes to the
issuer as from a handler written in Rexx (*ADDRESS in Python*), its
`RESULT` as the command's RC: RC is `v`, as when a handler written in Rexx
returns what such a routine gives (`test_raise_return_value` in
`Callbacks.testGroup`). The
`RexxError` keeps the condition object for this (`_rexx_condition`, set by
`raiseRexxError`; `raiseAgain` in `bridge.cpp`), within the same
interpreter instance. What reaches Python is what ooRexx's API gives a
native caller: since r13320 (#2123), a Rexx call from native code
(`CallRoutine`, `SendMessage`) gives it any condition the Rexx code raises
and does not trap, USER, NOTREADY, ERROR, FAILURE, LOSTDIGITS and the rest,
not only SYNTAX (before, they never reached it, and a plain `RAISE` even
cut the Rexx code short with no result). Every call from Python into Rexx
attaches its own activity (`intoRexx`), so such a condition stops there,
never unwinding Python's frames, reaches Python as a `RexxError`, and goes
back to the Rexx caller as itself (`test_signal_not_through_python` and
`test_other_conditions_round_trip` in `Callbacks.testGroup`, the "SIGNAL ON
past Python" checks in `t10_interpreter.py`). A HALT the Rexx code does not
trap is already SYNTAX 4.1 when it leaves it (its description, `ADDITIONAL`
and result gone); back in Rexx it is a HALT again, raised with
`RaiseCondition("HALT")` as Rexx code raises it: `SIGNAL ON HALT` traps
it, untrapped it is SYNTAX 4.1 again, and `CALL ON HALT` runs its handler
and the clause resumes with the call giving `.nil`. The 4.1 carries nothing
of the HALT, so a `RAISE HALT ... RETURN v`, one with no value and a Ctrl-C
look the same; with no value at all, a handler that only sets a flag to stop
cleanly would end in Error 91.999 around the assignment
(`test_halt_round_trip`). Since r13317 (#2126)
ooRexx no longer ignores a HALT that native code raises and nobody traps;
with an older thread interface the bridge falls back to `HaltThread`, a
Ctrl-C on that thread, so that the HALT is not lost.
Through an ADDRESS environment written in Python, a handler like any other
of ooRexx's, these conditions go back as a Rexx handler's would (*ADDRESS in
Python*), but a HALT is a HALT again there too: there is Python code in
between.

**A thrown condition goes through Python as itself too, and goes on.** A
condition thrown with ooRexx's `THROW` (RFE #31, r13541; experimental in
ooRexx) goes from caller to caller until something catches it, whatever its
name, as a SYNTAX error does. Rexx code that Python called throws one: the
call from Python returns with it pending, its condition object saying
`THROWN` `.true`, and Python gets a `RexxError` (`thrown` is `True`). If
Python does not catch it, `raiseAgain` throws the kept condition object again
with `ThrowObject` (r13554), which throws a copy of it when the native method
returns (a condition whose `THROWN` is not `.true` is raised with
`RaiseConditionObject`, which since r13554 always raises): a `CATCH` clause
or `SIGNAL ON` any number
of Rexx levels above the call to Python catches it, `CALL ON` does not trap
it, the `FINALLY` clauses of the levels it leaves run, and uncaught it is
error 4.1 (4.901 with its description), as with no Python in between
(`Throw.testGroup`). Keeping the condition object is what makes this one
call. `ThrowObject` is there when the thread interface's version is 105 or
more (r13568); with 104 (r13550 to r13553) `RaiseConditionObject` still went
by the object's `THROWN` and threw it again itself, and the bridge uses that. An uncaught thrown condition is not turned into
an error before a native caller sees it, as a HALT is, so nothing is lost on
the way.

**Python throws a Rexx condition with `oorexx.throw(condition, rc=None,
description=None, additional=None)`**, the arguments of `THROW condition rc
DESCRIPTION description ADDITIONAL additional` (and of ooRexx's `Throw`
API, in that order). In Python it is a `RexxError` like those made from a
condition (`condition`, `rc`, `description`, `thrown` set), raised by the
function, which Python code can catch. When it reaches the Rexx code that
called Python (`finish`), the bridge throws the condition there with
`context->Throw` (r13546), so it goes on from caller to caller as one
thrown in Rexx: it is the counterpart of `.py~raise`, with which Rexx code
raises a Python exception. A `list` or a `tuple` as `additional` is a Rexx
Array of its items, what `ADDITIONAL` usually is and what SYNTAX requires;
any other object goes as it would as an argument. `Throw` checks its
arguments as `THROW` does, so a name `THROW` does not accept (93.979), no
`rc` where one is needed (93.980), or an `rc` where none belongs (93.981) is
an error in the Rexx caller, raised and not thrown (the `Throw()` API's own
errors since r13787; 93.900 before). `Throw` does not return: ooRexx unwinds the native method with a
C++ exception, as `ThrowException` does. The bridge's methods are written
for that (their locals release what they hold in their destructors, and
none catches exceptions), and `throwFromPython` lets go of every Python
reference first, with the GIL, so the unwinding touches no Python state.
Until then the bridge had used only the `Raise` forms, which return. Before
`THROW` there was nothing a Python function could raise in Rexx but an
error: a condition raised with `RaiseCondition` goes one level, to code
that rarely expects it.

A `RexxError` carries the condition's parts as attributes (`condition`,
`code`, `rc`, `message`, `errortext`, `position`, `program`, `description`,
`traceback`, `thrown`),
as Tom Dyer's bridge in Alchemy does: Python code can tell errors apart, or
log where they happened, without parsing the text. They are read from the
condition (`DecodeConditionInfo`) under the kernel lock, when it is cleared,
and set on the exception with the GIL (`takeCondition`, `raiseRexxError` in
`bridge.cpp`); `None` when the error is not a Rexx condition. `traceback` is
not in `DecodeConditionInfo`'s result: it is the condition object's
`TRACEBACK` List, its lines joined by line ends, as Rexx shows them. The text of one that is not an error ends with
the condition's description, if it has one (`Rexx condition USER BADCONFIG:
missing key 'port'`), as ooRexx's error 4.901 does for an uncaught thrown
condition (r13550).

`.py~raise(exc)` raises a Python exception from Rexx code: `exc` is an
exception, or an exception class called with the rest of the arguments
(`.py~raise(.py~IndexError, i)`). It is the same SYNTAX 98.900, so Rexx
code can trap it, and Python gets the exception as itself.

### Subclassing

A Rexx class extends a Python class, so that Python calls the Rexx methods
where it would call the class's own, as `.js~extend` does in ooRexx/WASM and
`.net~extend` in ooRexx/.NET: the Rexx class is a subclass of `PyObject`,
and `.py~extend(class, base)` (or `py.extend`), once per class (its
`ACTIVATE` class method is the natural place), makes the Python class:

```rexx
w = .Worker~new(.py~kw("name", "worker"))
w~start; w~join

::class Worker subclass PyObject
::method activate class
  .py~extend(self, "threading.Thread")
::method run
  say "hello from" self~name
```

- **base**: a Python class, a dotted name (`"http.server.BaseHTTPRequestHandler"`,
  a builtin such as `"dict"`), or an Array of them. Python's
  `types.new_class` makes the class at run time, with any base, written in
  Python or in C, mixins and abstract base classes included: no code
  generation. It is named as the Rexx class and has one more base,
  `oorexx._Pair` (no state, so any base takes it), by which the bridge
  recognizes its instances. `.py~extend` answers it, and
  `.Worker~pyClass` is it later, for Python code that makes the objects
  itself (`json.dumps(x, cls=.MyEncoder~pyClass)`, `socketserver`'s
  handlers). It reaches the Rexx class only through a `WeakReference`: the
  Rexx class holds the Python class, not the other way round (a cycle across
  the two collectors would never be collected). The interpreter instance
  keeps every extended Rexx class (`.local["PY.EXTENDED"]`), as long as it
  lives: Python code may hold the Python class after Rexx dropped every
  reference to the Rexx class and its package (a routine made with
  `Interpreter.routine`, called once), and without it the Rexx collector
  took the class while Python still made objects of it ("the Rexx class of
  this Python class is gone"; seen about once in 400 runs of t50's stress
  test). Classes live that long in Python too.
- **The overrides**: every public method of the Rexx class and of its
  superclasses below `PyObject`, except `INIT`, `UNINIT`, `UNKNOWN` and
  names with a dot (Rexx's own: a dot cannot be part of a Python name),
  looked at when `extend` runs. Its Python name: the one given by
  `::ANNOTATE method do_get python "do_GET"`; else, for a `__dunder__`
  name, the lowercase one; else the base classes' attribute that matches
  without regard to case (`RUN` is `run`, `DOIT` is `doIt`); else the
  lowercase one. Two attributes that match (`foo` and `FOO`) are an error
  that asks for the annotation. `__new__`, `__init__`, `__del__` and the
  like cannot be overridden: `INIT` and `UNINIT` do that work.
- **The calls**: Python calls an override with its positional arguments,
  and a `.PyKwArgs` last if it passes keyword arguments
  (`kw["by"]`). `self` is the Rexx object. The result follows *Values*;
  the results of special methods are converted as Python requires
  (`__bool__`, `__contains__` to `bool`, `__len__`, `__hash__`, `__index__`
  to `int`, `__str__`, `__repr__`, `__format__` to `str`...).
- **The base's members**: `self~name:super(args)` is the base's own member,
  not the override (`PyObject`'s `UNKNOWN` resolves a name the class
  overrides through Python's `super()`). A member that is not overridden is
  reached as with any `.PyObject`: `w~start`.
- **Construction**: `.Worker~new(args)` makes the Rexx object, whose `INIT`
  calls `self~init:super(args)` (or has no `INIT`, and `PyObject`'s gets the
  arguments): that runs the base's `__new__` with the arguments (immutable
  bases, `str`, `int`, `float`, `tuple`, `bytes`, take their value there, so
  `INIT` can change it: `self~init:super("<" || name || ">")`), and then the
  base's `__init__` (`object`'s gets none: with `object` as the only base,
  arguments are an error, as in Python). The Rexx object has its Python
  object before the base's `__init__` runs, because some bases call
  overrides there (a `socketserver` handler does all its work in its
  constructor). When Python makes one itself (`Worker(...)`,
  `cls.__new__(cls, ...)`), the class's `__new__` makes the Rexx object
  first, with the same arguments (keyword arguments as a `.PyKwArgs`), and
  its `INIT` makes the Python object; a Python subclass of the class gets an
  object of its own class. An `INIT` that does not call `init:super` leaves
  the Rexx object without a Python object: using it is an error that says
  so. A base that calls an override from its `__new__` is not supported.
- **Identity**: the Python object comes back to Rexx as the Rexx object
  itself, a `Worker`, even for `str` or `int` bases (not as a Rexx string):
  `.py~list((w,))[0] == w`.
- **Lifetime**: the Rexx object and its Python object are a pair, which
  lives while Rexx holds the one or Python holds the other, and the
  collectors release it: nothing needs a hand (no `detach`). Each collector
  sees only its own side, so the bridge lets the link that keeps the other
  half alive point one way at a time. While Rexx holds the Rexx object, it
  holds its Python object (a reference), and the Python object reaches it
  through the bridge without holding it. When Rexx no longer does, the
  bridge holds the Rexx object, and the Rexx object no longer holds the
  Python object, so Python's collector decides: if Python no longer holds it
  either, the pair is over; if Python hands it to Rexx again (passes it, or
  calls an override), Rexx holds it again. The bridge learns that Rexx no
  longer holds it from an `UNINIT`: not the object's own, which runs only
  once, but a small sentinel's (`.PyPeerSentinel`), held only by the Rexx
  object and holding it, a new one each round, whose `UNINIT` queues it on
  the graveyard (see *Lifetime*: no native code in an `UNINIT`). Crossings
  are counted, so that a sentinel that missed one only arms a new one. The
  Python object's `__del__` says when it is gone (weak references would not
  do: instances of subclasses of `int`, `tuple` and `bytes` cannot have
  them). The class's `UNINIT`, if it has one, runs once, when the pair is
  over: the Python object is gone by then, so it cannot use it. The details
  are in `bridge.cpp`, *Pairs*; `Subclass.testGroup` and
  `t50_subclass.py` force both collectors.
- **Threads**: Python calls the overrides on its own threads, which attach
  to the interpreter instance for the call, as any callback; several at once
  need ooRexx 5.3.0. The overrides are Rexx methods, guarded unless declared
  `UNGUARDED`: a call on one thread waits while another thread is in a
  guarded method of the same object.

## Python → ooRexx

```python
import oorexx

with oorexx.Interpreter(rexx_path=["/my/classes"]) as rexx:
    print(rexx.run("hello.rex", "world"))        # CALL a program: its result
    print(rexx.eval("6 * 7"))                    # 42 (an int)
    times = rexx.routine("use arg a, b; return a * b")
    print(times(6, 7))                           # 42
    d = rexx.eval(".directory~new")              # a Rexx object
    d["NAME"] = "Ann"
    print(len(d), d["NAME"])
```

### Interpreter options

`oorexx.Interpreter(...)` exposes `rexx_path` (EXTERNAL_CALL_PATH; the
bridge adds its own folder, for `python.cls`, and ooRexx's folder of `.cls`
files, for the `logicalwrapper.cls` that `python.cls` requires: the `bin/`
beside the `lib/` that has `librexx`, or the folder of `rexx.dll`; so a Python
program needs no ooRexx on the `PATH`, `tests/python/t32_off_path.py`),
`extensions` (EXTERNAL_CALL_EXTENSIONS), `initial_address`
(INITIAL_ADDRESS_ENVIRONMENT), `load_libraries` (LOAD_REQUIRED_LIBRARY),
`command_environments={"NAME": callable}` (see *ADDRESS in Python*;
`add_command_environment` adds one later; registered with ooRexx's
`.CommandHandler` once the instance exists), `stdio` and `prefixes` (see
*Standard streams*).

### Standard streams

**Rexx's standard streams go through Python's by default**, as BSF4ooRexx
does with Java's (`bsf.redirectTo`, `BSF.InputStream`, `BSF.OutputStream`):
when Python creates an interpreter instance, the five `.local` monitors get
new destinations, `.input` and `.debugInput` a `.PyInputStream` reading
`sys.stdin`, `.output` a `.PyOutputStream` writing `sys.stdout`, `.error` and
`.traceOutput` one writing `sys.stderr`. So everything Rexx writes reaches
Python: `SAY`, trace output, error messages, and also `.output~lineout`,
`.error~lineout`, `.traceOutput~lineout`; console pulls and `LINEIN()` read
Python's input. Rexx is not mute in Jupyter or wherever Python redirects its
output (`contextlib.redirect_stdout`): the stream objects look up
`sys.stdout`, `sys.stderr`, `sys.stdin` at every call. `stdio=False` leaves
Rexx's own `.stdin`, `.stdout`, `.stderr`.

This replaces an I/O exit (RXSIO), which only sees `SAY`, trace output and
console pulls: what a program writes to the monitors directly bypassed it
and went to the process's file descriptors, invisible in a notebook.

**Each line carries a prefix**, BSF4ooRexx's, so that Rexx's lines stand out
in a log or a notebook: `REXXout>`, `REXXerr>`, `REXXtrc>`; for input,
`REXXin?>` and `REXXdbgIn?>` are written to `.output` as a prompt before
reading. The prefix goes at the start of every line, also after each line
feed inside a string. `prefixes=False` turns them off; a dict changes them
(`prefixes={"output": "rexx> ", "error": None}`, names as the monitors',
case-insensitive; `None` is no prefix). From Rexx, each stream has a
`prefix` attribute: `.output~current~prefix = .nil`.

A program started from Rexx keeps Rexx's streams; it can send them to
Python's with `call py.redirectTo` (or `.py~redirectTo`), BSF4ooRexx's
`bsf.redirectTo` with the same arguments: `py.redirectTo("P", input, output,
error, debugInput, traceOutput, prefixes)`, any argument omitted taking
Python's standard stream (or, for `debugInput` and `traceOutput`, the
stream of `.input` and `.error`), and `"R"` going back to Rexx's own.

Each line is a single `write` call, so lines from several threads do not
mix, and the stream methods are unguarded, as `.PyObject`'s (*Threads and
locks*, rule 5).

`python.cls` is loaded into every instance, so Python objects passed to Rexx
are `.PyObject`s and Rexx code can use `.py`.

### Rexx objects in Python

A Rexx object is an `oorexx.RexxObject`: `o.name(args)` sends the message
(names uppercased), `o[k]` and `o[k] = v` are Rexx's `[]` and `[]=`, `len()`
and iteration work, `str()` is its string value. Rexx results follow the
*Values* rule: `rexx.eval("6 * 7")` is the `int` 42 and a Rexx Array comes
back as a `list` (a copy); other objects stay proxies.

Two proxies of the same Rexx object are `==`, with the same hash (the
object's address: ooRexx does not move live objects, and the proxy keeps
its object alive), so either serves as a dict key; they are not `is`.
Comparing does not call Rexx's `=`, which would enter the interpreter for
every comparison and hash.

Messages can also be sent by name, with the methods of BSF4ooRexx's
`RexxProxy` (Java), under the same names: `o.sendMessage(name[, args])`
(`args` a list or tuple), `o.sendMessage0(name)` … `o.sendMessage5(name, a1,
…, a5)`, and `o.sendMessageScope(name, scope[, args])`, where the method
search starts at `scope`, a Rexx class, as in Rexx's `o~name:scope`. The name
is any string, uppercased as `o.name` is: one held in a variable, or one that
is no Python name (`"[]="`, `"||"`, `"<>"`). These eight names are Python
methods of `RexxObject`, so `o.sendMessage` never sends a Rexx message of
that name; `o.sendMessage("sendMessage")` does.

A Python thread that uses an interpreter attaches to it (`AttachThread`) for
the duration of the call, also when Rexx called the Python code and waits
for it (then the attach is nested): every call from Python runs in an
activity of its own, never in the thread context Rexx handed to native code.
This matters for conditions. ooRexx implements `SIGNAL ON` (and a `CATCH`
clause) by unwinding with a C++ exception, and a condition other than SYNTAX raised by Rexx code sent
a message on a borrowed context would look for its trap past the native
frames, in the Rexx code below Python; a `SIGNAL ON` or a `CATCH` there would unwind
through Python's C frames, and end the process. In an activity of its own
the condition stops at its boundary, as it does when Rexx code calls a
routine (`Callbacks.testGroup`; "SIGNAL ON past Python" and its "CATCH past
Python" twin in `t10_interpreter.py`).

## ADDRESS in Python

```python
def calc(command, ctx):
    try:
        ctx.setVar("RESULT", eval(command, {"__builtins__": {}, "max": max}))
        return 0                                 # RC
    except Exception as e:
        ctx.setVar("RESULT", str(e))
        return 1

with oorexx.Interpreter(command_environments={"CALC": calc}) as rexx:
    rexx.routine("""
        address calc
        '2 ** 10';      say rc result            -- 0 1024
        '1 / 0';        say rc result            -- 1 division by zero
    """)()
```

An ADDRESS environment written in Python is a command handler like any other
of ooRexx's (`.CommandHandler`, RFE #882, in the interpreter since r13288): the
bridge has no native command handler of its own. `python.cls`'s
`.PyCommandHandler` inherits `.CommandHandler`; its `command(command,
caller)` calls the Python callable with the command, always a `str`, and
ooRexx's `.CommandContext`, which Python uses as any Rexx object, with its own
names: `getVar`, `setVar`, `hasVar`, `dropVar`, `ctx["X"]`, `variables`,
`input()` and `output()` / `error()` (the `WITH` redirection as streams;
without `WITH`, an error, as for a Rexx handler), `isRedirected` (0 or 1),
`raiseError`, `raiseFailure` and `raise`, written `ctx.raise_(...)` since
`raise` is a Python keyword (*Names*). The return value is RC, whatever its
sign (`None`: 0): ERROR and FAILURE are raised only through the context, as
ooRexx itself never turns a handler's RC into a condition. A Python exception
in the handler is SYNTAX 98.900, as any other. The method is unguarded:
several threads may send commands to one environment at once.

A Rexx condition that the callable raises again (an `oorexx.RexxError` from
Rexx code it called) would be raised by the bridge in `command`, a Rexx
activation that does not trap it, where ooRexx ignores a condition other than
SYNTAX. So `command` traps any condition and gives it to the issuer as a
handler written in Rexx would: a thrown condition thrown on (`throw
propagate`: it goes through a handler written in Rexx too, and `CALL ON`
must not trap it), SYNTAX as itself (`raise propagate`), any
other through `caller~raise`, with its `DESCRIPTION` and `ADDITIONAL`, and
its `RESULT` (the `v` of a `RAISE ... RETURN v`; `.nil` when it has none) as
the command's RC. A HALT that the
Rexx code left untrapped is a HALT for the issuer, not the SYNTAX 4.1 a
routine called by a handler written in Rexx would give: there is Python code
in between, so the rule for Rexx code that Python calls applies. The bridge
raises it again, it falls on `command`, and `command`
gives it on with `caller~raise("HALT", 0)`, as a handler written in Rexx
would: `SIGNAL ON HALT` traps it, `CALL ON HALT` resumes with RC 0 (the
condition's description is the command), and untrapped it ends as SYNTAX 4.1.

Registering and removing are ooRexx's: from Rexx,
`.CommandHandler~register(name, .py~commandHandler(handler))` and
`.CommandHandler~deregister(name)`; from Python,
`Interpreter.add_command_environment(name, handler)` and
`remove_command_environment(name)`, which are that same `register` and
`deregister` (`registerHandler` in `bridge.cpp`, through the global
references to `.CommandHandler` and `.PyCommandHandler` that each instance
keeps). So registrations stack (the new handler covers the old one, and
`add_command_environment` returns the one covered, or `None`), removing gives
back the handler removed and uncovers the one below, a name with no handler
left is FAILURE RC 30, and the errors are the core's: a name with no handler,
SYNTAX 98.956 (a `RexxError` in Python; 93.900 before r13795). A handler that is not callable is a
`TypeError` in Python and SYNTAX 93.900 from `.py~commandHandler`.

Closing an instance releases its handlers' callables at once: before
`Terminate`, `close()` runs `py.closing` (`python.cls`), which lets every
`.PyCommandHandler`'s callable go (`PY.DROP`), and empties the graveyard.
Otherwise they would wait for a collection that runs their uninits, which may
never come while other instances live.

## Who starts whom

- **Python starts** (`python3 prog.py` with `import oorexx`): the module
  needs `librexx` and `librexxapi` on the library path, as any program that
  embeds ooRexx.
- **Rexx starts** (`rexx prog.rex` using numpy): the loader must find and
  load a libpython at run time. It takes the Python in `ORX_PYTHON`, else the
  one an installation recorded in `oorexxpython.cfg` next to the loader
  (*Installation*), else the `python3` on the `PATH`; asks that executable for its library, home and
  `sys.path`; loads that libpython with `RTLD_GLOBAL` (otherwise C extension
  modules such as numpy fail with undefined `Py*` symbols); initializes
  Python with `Py_InitializeEx(0)` and `PYTHONHOME` set to the executable's
  home for the initialization only (children started with `ADDRESS SYSTEM`
  do not inherit it), leaving the process's signals to ooRexx; and sets
  `sys.path`, `sys.executable` and `sys.argv` from what the executable said
  (so a virtual environment's packages are found too). Asking the executable
  is what makes the bridge load *that* Python, the one numpy and friends were
  installed for. Python is never finalized: it lives until the process ends.

## Signals

When **Rexx starts**, ooRexx owns the process's signals: Python is
initialized without its own handlers (`Py_InitializeEx(0)`), and a Ctrl-C
(SIGINT), SIGTERM or SIGHUP is a HALT in Rexx. Python code that Rexx calls
runs to its end first, as any native code: the HALT comes when it returns.

When **Python starts**, Python owns them, and keeps them once an
`Interpreter` exists. On Unix, ooRexx's first `RexxCreateInterpreter` takes
SIGINT, SIGTERM and SIGHUP from the host: it means to leave alone the
signals the host has set, but only SIGHUP's answer counts (an ooRexx bug,
not reported yet), and Python sets SIGINT only. Left alone, a Ctrl-C while Python runs
would be lost (no `KeyboardInterrupt`), SIGTERM would no longer end the
process, and `signal.getsignal()` would be wrong. So the bridge creates
every instance between a save and a restore of the three:

- **SIGTERM and SIGHUP** go back to what the host had. A SIGTERM ends the
  process also while Rexx code runs, as it would without the bridge.
- **SIGINT** gets the bridge's handler. While Rexx code runs for Python
  (between entering Rexx and the result, minus the Python code that Rexx
  calls meanwhile), it halts Rexx, as ooRexx would: with ooRexx's own handler
  if ooRexx installed one, else with `Halt()` on the bridge's instances.
  Otherwise it is Python's handler: a `KeyboardInterrupt`. A counter of the
  threads running Rexx for Python tells the two apart, so a Ctrl-C while any
  thread runs Rexx halts Rexx (all its activities, as ooRexx's handler does),
  and the main thread gets nothing.

The restore does not depend on the bug: if ooRexx leaves SIGINT alone, the
bridge's handler still halts Rexx while Rexx runs. A handler that Python
code installs later with `signal.signal` replaces the bridge's, as any
other. `tests/python/t90_signals.py` covers the cases.

On **Windows**, loading `rexx.dll` registers ooRexx's console control
handler, which is called before Python's (the C runtime's). Left alone, it
takes every Ctrl-C (lost while Python runs; a crash before the first
`Interpreter`, with no instance to halt) and ignores Ctrl-Break. So, in a
Python host, the module registers its own handler once `rexx.dll` is loaded,
and it is called first: a Ctrl-C while Rexx code runs for Python (the same
counter) goes on to ooRexx's handler, a HALT; any other Ctrl-C, and every
Ctrl-Break, goes to Python's handler for SIGINT or SIGBREAK in the C runtime
that Python and the bridge share (`-MD`), as the runtime's own console
handler would do, and with no handler the process ends, as Windows' default
does. Closing the console, logging off and shutting down go on as before.
`tests/python/t91_console_events.py` covers the cases, each in a console of
its own. With Rexx as the host, ooRexx's handler is the only one; a Ctrl-C
while Python code runs is lost there (on Unix it is a HALT once Python
returns).

## Threads and locks

Two global locks meet: CPython's **GIL** (a thread must hold it to use the C
API) and ooRexx's **kernel lock** (taken by every API call; ooRexx releases
it while native code runs). The rules:

1. **Python → Rexx: never hold the GIL while calling an ooRexx API that may
   run Rexx code.** The GIL is released (`PyEval_SaveThread`) around every
   such call and restored after. The deadlock this prevents: a Python thread
   runs Rexx holding the GIL, and that Rexx code waits for another Rexx thread
   (a guarded method, a queue, `REPLY`) which waits for the GIL. This
   includes converting Rexx objects to strings, which sends `string` and may
   run Rexx code. Making a Rexx string from bytes runs no Rexx code and may be
   done holding the GIL.
2. **Rexx → Python: every entry takes the GIL** with `PyGILState_Ensure` /
   `Release`, which works on threads Python has never seen (`START`,
   `REPLY`).
3. **A Python thread entering Rexx attaches** to the instance and detaches
   after.
4. **ooRexx runs native code with the kernel lock released**
   (`NativeActivation::run` releases it before calling a native method and
   takes it back after; the same for routines and exits), so a long Python
   call does not block other Rexx threads.
5. **A proxy method never holds a Rexx guard while in Python.** Every method
   of `.PyObject` and `.Python` but `init` is `UNGUARDED`: a proxy has no
   Rexx state that changes, and Python's state is protected by the GIL. A
   guarded method would hold the object's guard while Python runs, so
   another thread using the same proxy would wait for it: a deadlock when the
   first thread is itself waiting for that one (a Python thread pool calling
   a Rexx routine that uses `.py`, while the Rexx thread is inside
   `.py~sum(pool~map(...))`).

Each native method of the Rexx side therefore works in three phases: Rexx
arguments to plain values (ooRexx API only, no GIL); with the GIL, plain
values to Python objects, the Python work, and the result back to plain
values (Python API only); then the Rexx result, or the Python error raised as
a Rexx condition (ooRexx API only, no GIL).

`tests/rexx/Threads.testGroup` is the stress test of these rules: N Rexx
threads calling Python and M Python threads calling Rexx at once, with
callbacks both ways, under a timeout.

## Lifetime

**Python objects held by Rexx.** A `.PyObject` holds a strong reference.
Its `uninit` is not native: it is two Rexx clauses that send only built-in
messages, so it never gives up the kernel lock, and it only queues the
pointer on `.PyObject~graveyard`. The bridge drains that queue (no GIL) and
drops the Python references (with the GIL) at the start of every native
method and of every call from Python into Rexx. The queue is one for the
whole process, made by the bridge and kept by a global reference: a package
loaded while no other instance is alive is loaded afresh, with a new
`.PyObject` class, and a queue per class would be lost with the last
instance that used it. This avoids ooRexx bug #2101 (an uninit that releases the kernel lock
can crash `runUninits` when other threads create objects meanwhile), present
in every released ooRexx 5.x. The cost: a Python object is freed at the next
bridge call rather than at once, and a few may still be queued when the
program ends.

**Rexx objects held by Python.** The bridge keeps them in a per-instance
Directory (`InstanceData::keep` in `bridge.cpp`) rather than with one global
reference per object, because `ReleaseGlobalReference` does not release in
released ooRexx 5.x (bug #2100). Measured: 0.8–1.1 µs per object for the
Directory, 0.3–0.4 µs for global references, both invisible next to a bridge
call (2–8 µs). Global references are counted, so switching to them once a
fixed ooRexx is the minimum is a small change.

**A Rexx object going back to Rexx** (the result of Python code that Rexx
called, a Rexx condition Python lets through) is made a local reference of
the native context (`localRef`: an API call that answers it) before its
proxy is let go. A proxy that dies only queues its release, but another
thread that enters the instance meanwhile applies it, while this one is
still in native code: the object would then be held by nothing until the
caller has it, and a collection could take it. Measured: Python functions
that return a Rexx object whose proxy is their result's only reference,
called by 16 Rexx threads while Python threads force collections, crashed
the process within seconds; none since, 0 in 240,000 calls
(`t72_returned_rexx_objects.py`).

**Interpreters.** A Python object returned by Rexx to Python is given its
own reference before the thread detaches from the instance, so a garbage
collection on another thread cannot free it before the GIL comes back
(`tests/python/t20_returned_objects.py`). The thread that created an
interpreter stays attached until `close()`: before r13348, detaching it
made `Terminate` wait forever (ooRexx bug #2107); it is right on every
version, so it stays.

**ooRexx versions.** CI builds ooRexx's main/trunk from SVN at its newest
revision in every run; the minimum is the newest revision the bridge has
been verified on, ooRexx 5.3.0 r13854. `python.cls` traps errors with CATCH
clauses (RFE #31, r13514, language level 6.07), so an older ooRexx cannot
even translate it; before r13517 a CATCH clause's condition object could be
collected before the clause got it (a crash, seen in
`tests/python/t72_returned_rexx_objects.py` under load). The tests and the
samples use FINALLY clauses (the second half of RFE #31, r13524) for what
must run however a block ends (Python's `with` and `try ... finally`:
closing a connection, shutting a thread pool down, a context manager's
`__exit__`, removing a command environment), within the rules FINALLY has
since r13535; and since r13522 (ooRexx bug #2174) the value of a `RAISE ...
RETURN v` is the condition's `RESULT` for every condition, which the
tests expect (see *Exceptions*). Thrown conditions (RFE #31 again: the
`THROW` instruction, r13541, experimental in ooRexx, and the `Throw` API,
r13546, which `oorexx.throw` uses) go through Python as themselves (the
bridge passes one on with the `ThrowObject` API, r13554: since then
`RaiseConditionObject` always raises), and
`python.cls` passes one on with `THROW PROPAGATE` (see *Exceptions*); since
r13550 one that nothing catches is error 4.901, which shows its description,
and a `RexxError`'s text shows it in the same way. The bridge
needs ooRexx's `.CommandHandler` (RFE #882, the base of *ADDRESS in Python*)
and, for conditions other than SYNTAX to go through Python as themselves,
ooRexx's fix for #2123 (r13320; see *Exceptions*);
Python's `bool` is ooRexx's own `.LogicalWrapper` (`logicalwrapper.cls`,
new in r13278; see *Values*), and before r13286 `IsInstanceOf` could corrupt
ooRexx's heap when other threads ran Rexx (ooRexx bug #2122; the bridge asks
it of every Rexx value that goes to Python). The native API used is 5.2.0's
plus `RaiseConditionObject` (thread interface 104, RFE #883, r13329, safe for
a SYNTAX since r13344; with an
older interface `raiseAgain` falls back to `RaiseException` and
`RaiseCondition`, losing a SYNTAX's description and an ERROR's RC), but 5.2.0 has no
`logicalwrapper.cls`, and it also crashed when an interpreter was used from
several threads at once (in its tables of activities, `AttachThread`,
`addWaitingActivity`; fixed by r13265), and has bug #2102, which slows down
programs that make many proxies. Some tests and the Reference still describe
what happens before r13275 (ADDRESS environments registered from several
threads, bugs #2111 and #2112): that is for ooRexx builds between the two,
which cannot load the bridge now, and goes with the next change there.

**Objects shared between interpreters.** All interpreter instances in a
process share one object memory and one garbage collector, and `.environment`
is common to all of them. So a Rexx object made in one instance can be used
in another, whether Python passes it or Rexx code leaves it in
`.environment`, and it lives as long as any instance reaches it. The bridge
accepts this rather than forbid it (a ban could not see what crosses through
`.environment`), and nothing it keeps belongs to one instance in a way that
would break it:

- `close()` empties the instance's keep Directory before `Terminate`: the
  Rexx objects only Python held become collectable, and those another
  instance reaches survive.
- The Python objects that the instance's `.PyObject`s held are dropped as
  their uninits run, during `Terminate` or in a later collection in any
  instance, through the process-wide graveyard. A `.PyObject` another
  instance still reaches keeps its Python object.
- A Python proxy of a closed instance's object (`oorexx.RexxObject`) cannot
  be used, nor passed to another instance: its object may be gone. ooRexx
  reuses the address of a terminated instance for a later one, so proxies
  identify their instance by a handle of the bridge's, never reused, not by
  the `RexxInstance` pointer.

`tests/python/t30_instances.py` checks all of this.

The ooRexx bugs the bridge has found, and what in the code depends on each,
are listed in [`../notes/oorexx-bugs.md`](../notes/oorexx-bugs.md).

## Names

The Rexx package is `python.cls`, with the entry object `.py` and the proxy
class `.PyObject`; its native library is `librexxpython.so`. Its class
`.PyCommandHandler` makes a Python callable an ooRexx command handler. The
Python module is `oorexx`, with `oorexx.Interpreter`, `oorexx.RexxObject` and
`oorexx.RexxError`. A Rexx message named like a Python keyword is written
with a trailing underscore (PEP 8's convention): `o.raise_(...)` sends
`RAISE`; one underscore, only after a keyword (`rexxProxyGetAttr`).

## Licence

Apache License 2.0, as BSF4ooRexx: a patent grant, compatible with Python's
licence and the PyPI world, and no obstacle to distribution with ooRexx.
