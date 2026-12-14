# dataset.jl: read a scenario set from data/processed/<name>/ the same way as the Python DataLoader.
# Parameters default to config/simulations/demo.yaml; change them with keywords, e.g.
#   d = load_dataset("100_sc_5_weeks_seed42"; objective = "joint", binary = true)
include(joinpath(@__DIR__, "toy_data.jl"))   # for mean_cvar

const REPO = normpath(joinpath(@__DIR__, "..", ".."))

"""Read one processed CSV as a tensor [h, t, w].
Rows are (week, hour), week by week; columns 3:end are the scenarios. Python reshapes row by row
(reshape(n_T, n_H, -1)); Julia's reshape is column by column, so we index the row directly."""
function read_tensor(path)
    lines = readlines(path)
    rows = [split(l, ',') for l in lines[2:end] if !isempty(l)]
    week = [parse(Int, r[1]) for r in rows]
    hour = [parse(Int, r[2]) for r in rows]
    vals = [parse(Float64, r[j]) for r in rows, j in 3:length(rows[1])]   # (n_T * n_H, n_Omega)
    n_T, n_H, n_O = length(unique(week)), length(unique(hour)), size(vals, 2)
    # check the row order the formula below assumes: row (t-1) * n_H + h is week t-1, hour h-1
    @assert all(week[(t-1)*n_H+h] == t - 1 && hour[(t-1)*n_H+h] == h - 1 for t in 1:n_T, h in 1:n_H)
    return [vals[(t-1)*n_H+h, w] for h in 1:n_H, t in 1:n_T, w in 1:n_O]
end

function load_dataset(name;
        epsilon = 1e-5, tau_G = 0.5, objective = "nbs",
        alpha_G = 0.9, beta_G = 0.5, alpha_L = 0.9, beta_L = 0.5,
        strike_lower = 0.0, strike_upper = 200.0, volume_lower = 0.0, volume_upper = 600.0,
        quota_lower = 0.1, quota_upper = 10.0,
        binary = false, delta_V = 1.0,
        guess = false, guess_strike = nothing, guess_volume = 350.0)
    dir = joinpath(REPO, "data", "processed", name)
    sc_prices = read_tensor(joinpath(dir, "prices.csv"))
    sc_p_G = read_tensor(joinpath(dir, "production.csv"))
    sc_p_L = read_tensor(joinpath(dir, "consumption.csv"))
    @assert size(sc_prices) == size(sc_p_G) == size(sc_p_L) "shapes differ"
    n_H, n_T, n_Omega = size(sc_prices)
    prob = fill(1 / n_Omega, n_Omega)

    # disagreement point, as DataLoader.disagreement_point
    phi_G = vec(sum(sc_prices .* sc_p_G, dims = (1, 2)))
    phi_L = -vec(sum(sc_prices .* sc_p_L, dims = (1, 2)))
    d_G = mean_cvar(phi_G, prob, alpha_G, beta_G)
    d_L = mean_cvar(phi_L, prob, alpha_L, beta_L)
    W_max = sum(prob .* (phi_G .+ phi_L)) - d_G - d_L

    return (
        name = name,
        epsilon = epsilon, tau_G = tau_G, objective = objective,
        alpha_G = alpha_G, beta_G = beta_G, alpha_L = alpha_L, beta_L = beta_L,
        strike_lower = strike_lower, strike_upper = strike_upper,
        volume_lower = volume_lower, volume_upper = volume_upper,
        quota_lower = quota_lower, quota_upper = quota_upper,
        binary = binary, delta_V = delta_V,
        guess = guess, guess_strike = guess_strike, guess_volume = guess_volume,
        n_H = n_H, n_T = n_T, n_Omega = n_Omega,
        sc_prices = sc_prices, sc_p_G = sc_p_G, sc_p_L = sc_p_L, pi = prob,
        d_G = d_G, d_L = d_L, W_max = W_max,
    )
end
