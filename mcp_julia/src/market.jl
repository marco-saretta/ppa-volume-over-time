# market.jl: market (price-taking) equilibrium, eq:mk_mcp in 03_4, solved with PATH.
# Run from the repo root:  julia --project=mcp_julia mcp_julia/src/market.jl
# or in the REPL:          include("mcp_julia/src/market.jl")
using JuMP, PATHSolver
include(joinpath(@__DIR__, "toy_data.jl"))
println("market.jl runs")
