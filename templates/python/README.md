# Standalone matrix example

A standalone Python application, independent of Slurm. Commands below assume
you are in this template directory (or a project created from it).

```bash
python3 -m venv .venv
source .venv/bin/activate
python3 -m pip install -r requirements.txt
python3 /opt/odev/src/config_add.py config_spec.json
python3 main.py --config configs/config_001.json
```

For an existing odev project, generate its config from any directory with:

```bash
odev create config --workflow python --project manual_project
```

This reads `<odev_data_path>/projects/python/manual_project/config_spec.json`
and saves the numbered config in that project's `configs/` directory. Missing
workflow/project flags are prompted using the usual odev dialogs. This command needs neither GitHub
authentication nor an installed Python workflow when the project already exists.

## Files

| File | Purpose |
|---|---|
| `config_spec.json` | Parameter definitions: types, defaults, inclusive ranges and choices. |
| `/opt/odev/src/config_add.py` | Shared odev helper that validates settings and creates numbered configs. |
| `configs/config_001.json` | Generated values for one experiment; read by `main.py`. |
| `main.py` | Program entry point; initially a matrix calculation and correctness check. |
| `slurm.options` | Job resource options, generated in the project at creation. |
| `main.sbatch` | Batch application entry point; resources are passed by `run.sh`. |
| `logs/` | Batch output and errors; created on first submission. |

## Create an experiment

The definitions currently allow:

| Parameter | Default | Valid values |
|---|---|---|
| `matrix_size` | `3` | Integer from 1 to 4096 |
| `precision` | `float64` | `float32` or `float64` |
| `a_value` | `1.0` | Finite number from -100 to 100 |
| `b_value` | `2.0` | Finite number from -100 to 100 |

Edit `config_spec.json` to change defaults or accepted ranges. The generator
reads the JSON definitions file passed as a positional argument, uses Python's
standard library plus odev's PyYAML dependency, and writes experiment files in
the `configs/` directory beside `config_spec.json`. The directory is created
automatically; the specification remains at the project root. Filename padding
follows `config_index_width` in the CLI's `vars.yml` (default: 3, giving `config_001.json`). This is a minimum width, not an
index limit. Existing indices are skipped even if their filename padding differs.

```bash
python3 /opt/odev/src/config_add.py config_spec.json
matrix_size (1-4096) [3]: 128
precision (float32|float64) [float64]: float32
a_value (-100-100) [1.0]:
b_value (-100-100) [2.0]:
```

On the first invocation this creates `configs/config_001.json`:

```json
{
  "matrix_size": 128,
  "precision": "float32",
  "a_value": 1.0,
  "b_value": 2.0
}
```

Press Enter to accept a default. Invalid input repeats the same prompt without
an intervening error message. Fields are asked in their definitions-file order.
Subsequent invocations create
`configs/config_002.json`, and so on, choosing the first unused positive number.
Existing files are never overwritten. No file is created until all answers are
valid. Ctrl+C or end-of-input cancels without creating a config.
Use `python3 /opt/odev/src/config_add.py --help` for command usage.

The definitions file is not an experiment config. Run the generated file:

```bash
python3 main.py --config configs/config_001.json
```

`main.py` retains basic input checks but does not read the definitions or enforce
their experiment ranges. Manually edited configs bypass the generator's bounds.

## Read the calculation

`main.py` performs four steps:

1. Read the four application parameters from the experiment config.
2. Create square matrices filled with `a_value` and `b_value`, respectively.
3. Calculate `C = A @ B` using NumPy (`@` means matrix multiplication).
4. Verify that every result element equals `matrix_size * a_value * b_value`.

With the defaults, the result is:

```text
[[6. 6. 6.]
 [6. 6. 6.]
 [6. 6. 6.]]
```

The program prints A, B and C for sizes up to 5, then reports whether the check
passed. An incorrect result exits with an error. `float32` uses half the matrix
storage of `float64`, with lower numerical precision. Larger matrices use more
memory and computation; start small. The constant inputs make results easy to
inspect; this is a learning example, not a comprehensive numerical benchmark.

The application performs no worker selection or CPU-affinity handling. Before
importing NumPy, it reads `SLURM_CPUS_PER_TASK` when present and sets OpenMP,
OpenBLAS and MKL thread limits to the allocated CPU count. Without that variable,
it preserves the existing environment. This policy belongs to the example
application; the workflow only requests resources and launches the program.

## Helper location and Slurm

The examples use the installed helper at `/opt/odev/src/config_add.py`. When
working directly in this repository, use `../../src/config_add.py` instead.
The helper is shared; it is not copied into each application template.

Every Python project includes `main.py`, `main.sbatch` and a generated
`slurm.options`. There is no creation-time backend choice or backend metadata.
`--project`/`-p` selects the project; `--push` is long-only.

```bash
odev create python --project example --push 0
odev create config --workflow python --project example
odev build python --project example
```

The application configuration asks only matrix questions and is saved under
`configs/`. Build prepares `.venv` from `requirements.txt`. Before asking for a
configuration index, run checks the project, its prepared Python environment,
and whether any numbered configuration exists.

Choose execution at run time:

```bash
odev run python --project example --config 1
odev run python --project example --config 1 --slurm srun
odev run python --project example --config 1 --slurm sbatch
odev run python --project example --config 1 --numa 0
```

Without `--slurm`, execution is local. `srun` requests resources and keeps output
in the terminal. `sbatch` submits `main.sbatch` and returns a job ID; its `srun`
executes the program within that allocation. Slurm and shared MUNGE authentication
must already be configured. Slurm runs also validate the current machine's
controller assignment and worker membership in the CMDB.

### Job resource options

`src/slurm_options_add.sh` generates the project's `slurm.options` using the
installed Slurm configuration and CMDB. The current generator defaults to the
local worker as its node list. Review the generated file before submitting.
For example:

```text
--partition=debug
--nodelist=odev-development-01
--nodes=1
--time=00:02:00
--ntasks=1
--ntasks-per-node=1
--cpus-per-task=1
```

Each line is one long Slurm option, without shell quoting. Blank lines and
comments are ignored. `src/slurm_options_read.sh` is sourced by the workflow to
populate the options array; the options file itself is read as data, never
executed. The reader checks the format and basic CPU/task counts; Slurm checks
whether the requested resources are available and supported. Job name, working
directory and log paths are controlled by odev, not by this file.

The workflow reads the existing project file when launching. It does not
currently regenerate it automatically on every run. To regenerate it explicitly:

```bash
project_path="$(python3 "$ODEV_PATH/src/odev_path.py" projects)/python/example"
"$ODEV_PATH/src/slurm_options_add.sh" "$project_path"
```

This replaces the project's options file. Without a destination argument, the
generator writes to the configured temporary directory instead.

### Launching and output

Standalone `workflows/python/run.sh` calls `srun` or `sbatch` directly using the
resource options. The job name is `python/<project>`, and the working directory
is the project root. Batch submission creates `logs/` if missing, preserving
existing files. Standard output goes to `logs/main.config_001-<job-id>.out`; errors go to
`logs/main.config_001-<job-id>.err`. Batch submission also captures the project's options
in memory before submitting and writes `logs/main.config_001-<job-id>.opt` after
receiving the job ID. The prefix combines `main` with the selected configuration
filename without `.json` (for example, `config_002.json` uses `main.config_002`).
The `.opt` file records only resource options, not the odev-controlled
job name/log paths or application config. A failed submission creates no snapshot.
The batch script does not reread/print the options file. Local and foreground
runs keep terminal output; foreground `srun` creates no submission snapshot.

`main.sbatch` contains no `#SBATCH` directives: allocation options must reach
`sbatch` before the script starts. It receives the selected application config
as its first argument and launches `main.py` with the project's `.venv`.
Direct `sbatch main.sbatch` does not read `slurm.options` and also needs an
explicit configuration argument; use the odev command for the complete setup.

NumPy thread settings belong to `main.py`. Before importing NumPy, the example
uses `SLURM_CPUS_PER_TASK` to set OpenMP, OpenBLAS and MKL thread limits. Local
runs without that variable preserve their existing environment. Multiple tasks
run independent copies of the example; they do not distribute a single matrix
calculation across workers.

Execution resolves `--config 1` against files in `configs/`, regardless of
filename padding. Completion supports project names with `--project`/`-p`,
configuration indices, `srun`/`sbatch`, and the CMDB's NUMA indices.
`--numa` and `--slurm` are mutually exclusive. NUMA execution remains a placeholder
that prints “To be implemented” without launching anything.

The project, configuration and `.venv` must be accessible at the same path on
the selected workers. CMDB assignment checks and resource options do not enforce
Booking permissions; scheduler-side reservation enforcement remains pending.
