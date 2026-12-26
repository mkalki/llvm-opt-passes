# Benchmark results

Written by `bench/run.sh` from a real run; nothing here is edited by hand.
Pipelines: baseline = clang -O0 + mem2reg + loop-simplify; custom = baseline + custom-opt;
o2 = clang -O2. All three use `llc -O2` as backend. Time is wall time of the whole process.

## Environment

- Date: 2026-12-26T14:27Z
- CPU: 11th Gen Intel(R) Core(TM) i5-11300H @ 3.10GHz (8 logical CPUs)
- Memory: 3805 MB, kernel: Linux 6.18.33.2-microsoft-standard-WSL2
- LLVM: Ubuntu LLVM version 18.1.3
- Compiler: Ubuntu clang version 18.1.3 (1ubuntu1)
- Valgrind: valgrind-3.22.0
- Command: bench/run.sh (RUNS=5)

## Results

| kernel | pipeline | static IR instrs | cachegrind instrs (I refs) | median time of 5 (ms) | checksum |
| :--- | :--- | ---: | ---: | ---: | ---: |
| atax | baseline | 115 | 45206867 | 20.2 | 6932344195051487744 |
| atax | custom | 115 | 45206867 | 18.7 | 6932344195051487744 |
| atax | o2 | 205 | 17082818 | 14.9 | 6932344195051487744 |
| gemm | baseline | 121 | 57502475 | 13.9 | 17464937708718220288 |
| gemm | custom | 121 | 57542475 | 20.1 | 17464937708718220288 |
| gemm | o2 | 130 | 24124655 | 10.6 | 17464937708718220288 |
| stencil2d | baseline | 175 | 79377473 | 14.8 | 5844146723780398550 |
| stencil2d | custom | 175 | 79377487 | 15.7 | 5844146723780398550 |
| stencil2d | o2 | 353 | 23266996 | 13.5 | 5844146723780398550 |

All checksums match (each kernel: baseline = custom = o2).
