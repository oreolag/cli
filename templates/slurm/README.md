# Slurm job template

This directory contains only Slurm execution files. The standalone matrix
application, parameter definitions and dependencies live in `../python`.
The shared configuration helper lives in `../../src/config_add.py`.

First follow the Python template's README to install its dependencies, generate
an experiment config, and run the application directly.

Then copy `job.sh` into your Python project directory. From that directory, on
an already configured Slurm cluster where you are authorized to submit jobs:

```bash
sbatch job.sh
# Or choose another generated experiment config:
sbatch job.sh config_002.json
squeue --me
```

The default config is `config_001.json`. Output and errors are written to
`matrix-<job-id>.out` and `matrix-<job-id>.err`.

The project files and Python environment must be available on the execution
server. Slurm transfers the batch script, not the application or config files.
Adapt account, partition and Python environment setup to your cluster.

The script requests one server, one task and two CPUs, using CPU-core binding
and local memory placement. These require configured Slurm task plugins and
do not guarantee confinement to a single NUMA region. CPU allocation does not
automatically configure NumPy's thread count; a launcher is a subsequent step.

The application remains independent of Slurm. This template does not implement
booking enforcement, resource-pool setup, GPU execution or distributed matrix
multiplication.
