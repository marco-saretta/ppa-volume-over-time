# toy_bilevel.jl: the bilevel NBS (bilevel.jl, Gurobi) on the toy.
# Run from the repo root:  julia --project=mcp_julia mcp_julia/src/toy_bilevel.jl
# Target (2026-11-19): V 15, S 30.277778, w_G = w_L = 112.5, W* 225.
include(joinpath(@__DIR__, "bilevel.jl"))

d = toy_data()
println("=== toy bilevel | Gurobi ", Gurobi._GUROBI_VERSION, " | d_G $(d.d_G)  d_L $(d.d_L)  W_max $(d.W_max)")
for (objective, binary) in (("nbs", false), ("nbs", true), ("joint", false), ("joint", true))
    dd = merge(d, (objective = objective, binary = binary))
    m = build_bilevel(dd)
    set_silent(m)
    r = solve_bilevel(m, "toy $objective $(binary ? "binary" : "bilinear")")
    if objective == "joint" && r !== nothing
        # the joint objective leaves S free; the split row w_G = tau W gives the exact NBS strike
        W = r.w_G + r.w_L
        S_split = (value(m[:aux_sv]) + (d.tau_G * W - r.w_G) / d.n_T) / r.V
        println("      S from the split row: $(round(S_split, digits = 6))")
    end
end
