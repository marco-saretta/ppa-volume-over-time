# offers.jl: alternating-offers equilibrium (Binmore, Rubinstein and Wolinsky 1986) as an MCP, 03_5, solved with PATH.
# Run from the repo root:  julia --project=mcp_julia mcp_julia/src/offers.jl
# or in the REPL:          include("mcp_julia/src/offers.jl")
using JuMP, PATHSolver
include(joinpath(@__DIR__, "toy_data.jl"))
println("offers.jl runs")
