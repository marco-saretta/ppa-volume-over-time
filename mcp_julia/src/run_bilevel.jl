# run_bilevel.jl: solve the bilevel (bilevel.jl) on a processed scenario set and write the solution
# to a folder of plain CSV files, so it can be compared with the gurobipy run.
#
# Run from the repo root:
#   julia --project=mcp_julia mcp_julia/src/run_bilevel.jl 100_sc_5_weeks_seed42 joint binary <outdir> [threads]
# arguments: data set, objective (nbs | joint), binary | bilinear, output folder, Gurobi threads (default 4;
# 0 = all cores, as the user's main.py, which sets no Threads)
include(joinpath(@__DIR__, "bilevel.jl"))
include(joinpath(@__DIR__, "dataset.jl"))

name, objective, form, outdir = ARGS[1], ARGS[2], ARGS[3], ARGS[4]
threads = length(ARGS) >= 5 ? parse(Int, ARGS[5]) : 4
mkpath(outdir)
d = load_dataset(name; objective = objective, binary = (form == "binary"))
# Gurobi parameters of config/simulations/default.yaml (the user's pipeline)
solver = (MIPGap = 1e-6, NumericFocus = 0, FeasibilityTol = 1e-6, OptimalityTol = 1e-6,
          Cuts = -1, Presolve = 0, TimeLimit = Inf, Threads = threads)
println("Gurobi ", Gurobi._GUROBI_VERSION, " | $name $objective $form | d_G $(d.d_G) d_L $(d.d_L) W_max $(d.W_max)")
m = build_bilevel(d; solver = solver)
set_attribute(m, "LogFile", joinpath(outdir, "gurobi.log"))
r = solve_bilevel(m, "$name $objective $form")
r === nothing && (println("no solution to write (interrupted or infeasible)"); exit(1))

# write vectors / matrices as CSV (one row per line), scalars in scalars.csv
writevec(f, x) = open(joinpath(outdir, f), "w") do io
    for v in x
        println(io, repr(v))
    end
end
writemat(f, X) = open(joinpath(outdir, f), "w") do io
    for i in axes(X, 1)
        println(io, join(repr.(X[i, :]), ","))
    end
end
H, T, O = d.n_H, d.n_T, d.n_Omega
open(joinpath(outdir, "scalars.csv"), "w") do io
    for k in (:V, :aux_sv, :w_G, :w_L, :u_G, :u_L, :zeta_G, :zeta_L, :ln_w_G, :ln_w_L)
        haskey(object_dictionary(m), k) || continue
        println(io, "$k,", repr(value(m[k])))
    end
    println(io, "objective,", repr(objective_value(m)))
    println(io, "runtime,", repr(solve_time(m)))
    println(io, "gap,", repr(relative_gap(m)))
end
writevec("phi_G.csv", value.(m[:phi_G]))
writevec("phi_L.csv", value.(m[:phi_L]))
writevec("eta_G.csv", value.(m[:eta_G]))
writevec("eta_L.csv", value.(m[:eta_L]))
writemat("rho.csv", value.(m[:rho]))                                    # (T, O)
q = value.(m[:q])
writemat("cost.csv", [sum(d.sc_prices[h, t, w] * q[h, t, w] for h in 1:H) for t in 1:T, w in 1:O])  # (T, O)
writemat("q.csv", reshape(q, H, T * O))                                 # column (t, w) = t + T (w - 1)
println("written to $outdir")
