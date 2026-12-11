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
| `BACKEND_NAME` | Project backend: `local` or `slurm`. |
| `main.sbatch` | Batch launcher, included only for Slurm projects. |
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

The application contains no workers, CPU-affinity handling, Slurm variables or
scheduler metadata. NumPy may use multiple threads according to its numerical
backend and execution environment.

## Helper location and Slurm

The examples use the installed helper at `/opt/odev/src/config_add.py`. When
working directly in this repository, use `../../src/config_add.py` instead.
The helper is shared; it is not copied into each application template.

Python projects default to local execution. `--project`/`-p` selects the project;
`--push` is long-only and `--backend`/`-b` defaults to `local`:

```bash
odev create python --project example --push 0
```

To include the optional Slurm batch launcher:

```bash
odev create python --project example --push 0 --backend slurm
odev create config --workflow python --project example
odev build python --project example
```

Every new project has a `BACKEND_NAME` file containing `local` or `slurm`.
For `--backend slurm`, project creation copies `main.sbatch` and prepends
`config_spec_slurm.json` definitions to the project's `config_spec.json`.
The separate Slurm specification is not copied into the project. Local projects
keep only the Python questions and do not receive a batch launcher.

`odev create config` asks `slurm.partition`, `slurm.nodes`, `slurm.ntasks`,
`slurm.cpus_per_task` and `slurm.time` before the matrix questions. Answers are
stored in a nested `slurm` object alongside the application values. Edit the
project's merged specification to change question defaults, or a generated
configuration to change one experiment. Python environment preparation is
unchanged; `main.py` accepts the Slurm section but only uses matrix settings.

The selected configuration's Slurm settings are passed as command-line resource
options for both Slurm modes, overriding the batch script's fallback directives.

```bash
odev run python --project example --config 1              # local (unchanged)
odev run python --project example --config 1 --slurm srun
odev run python --project example --config 1 --slurm sbatch
odev run python --project example --config 1 --numa 0
```

`--numa` and `--slurm` are mutually exclusive. Slurm execution requires a project
created with `--backend slurm`, a prepared `.venv`, Slurm tools, and a valid
current-machine controller assignment in the CMDB. `srun` waits for resources
and returns terminal output; `sbatch` returns a job ID and writes batch output.
Before batch submission, odev creates the project's `logs/` directory if missing.
Standard output goes to `logs/slurm-<job-id>.out`; standard error goes to
`logs/slurm-<job-id>.err`. Existing directories and logs are preserved. Local
execution and `--slurm srun` continue to print to the terminal.
NumPy/OpenMP thread limits follow `slurm.cpus_per_task`. Multiple tasks run
independent copies of this example; they do not distribute a matrix calculation.

`--numa N` is a placeholder: it prints “To be implemented” and exits without
running the program or submitting a Slurm job. Its flag and NUMA-index completion
remain available; CPU/memory placement will be developed separately.

The recommended submission command is `odev run python --project example --config 1 --slurm sbatch`.
For direct Slurm use, submit from the prepared project directory:

```bash
# Direct sbatch requires the log directory to exist before submission.
mkdir -p logs
sbatch main.sbatch
# Or select another configuration:
sbatch main.sbatch configs/config_002.json
```

Direct `sbatch main.sbatch` uses the resource directives in the script; it does
not translate the JSON Slurm settings into resource options. The odev launcher
performs that translation.

Execution resolves `--config 1` against files in `configs/`, regardless of
filename padding. Project completion uses `--project`/`-p`; configuration-index
completion lists the selected project's unambiguous indices from `configs/`.

The project, configuration and `.venv` must be accessible at the same path on
the selected worker. The backend flag adds launcher files; it does not install
Slurm. Without execution flags, `odev run python` continues to run locally.
