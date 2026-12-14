# toy_data.jl: toy data shared by the three models (agreed 2026-11-19).
# 1 week, 3 hours, 3 scenarios. Each model file loads it with include.
#
# toy_data() returns a NamedTuple with the same field names as the Python DataLoader
# (src/ppa_vot/data_ops/data_loader.py), so bilevel.jl reads d.sc_prices, d.d_G, ... as model.py does.
# Arrays are indexed [h, t, w] like the Python tensors [h, t, omega].

"""(1 - beta) E[phi] + beta CVaR_alpha[phi], CVaR = mean of the worst (1 - alpha) mass.
Line by line the same as DataLoader.mean_cvar."""
function mean_cvar(phi, prob, alpha, beta)
    tail_mass, tail_sum = 1 - alpha, 0.0
    for w in sortperm(phi)                  # worst scenario first (np.argsort)
        take = min(prob[w], tail_mass)      # the last scenario may enter only in part
        tail_sum += take * phi[w]
        tail_mass -= take
        tail_mass <= 1e-12 && break
    end
    cvar = tail_sum / (1 - alpha)
    return (1 - beta) * sum(prob .* phi) + beta * cvar
end

function toy_data()
    # prices lambda[h, t, w], EUR/MWh
    sc_prices = zeros(3, 1, 3)
    sc_prices[:, 1, 1] = [50, 20, 10]
    sc_prices[:, 1, 2] = [40, 50, 20]
    sc_prices[:, 1, 3] = [80, 40, 60]
    sc_p_G = fill(5.0, 3, 1, 3)             # production P^G, MWh
    sc_p_L = fill(5.0, 3, 1, 3)             # consumption P^L, MWh
    n_H, n_T, n_Omega = size(sc_prices)
    prob = fill(1 / n_Omega, n_Omega)       # equiprobable scenarios

    alpha_G, beta_G = 2 / 3, 0.5
    alpha_L, beta_L = 2 / 3, 0.5

    # disagreement point, as DataLoader.disagreement_point: merchant earnings per scenario
    phi_G = vec(sum(sc_prices .* sc_p_G, dims = (1, 2)))
    phi_L = -vec(sum(sc_prices .* sc_p_L, dims = (1, 2)))
    d_G = mean_cvar(phi_G, prob, alpha_G, beta_G)
    d_L = mean_cvar(phi_L, prob, alpha_L, beta_L)
    W_max = sum(prob .* (phi_G .+ phi_L)) - d_G - d_L

    return (
        name = "toy3x3",
        # NBS
        epsilon = 1e-5, tau_G = 0.5, objective = "nbs",   # "nbs" or "joint"
        # risk aversion
        alpha_G = alpha_G, beta_G = beta_G, alpha_L = alpha_L, beta_L = beta_L,
        # contract bounds
        strike_lower = 0.0, strike_upper = 200.0,
        volume_lower = 0.0, volume_upper = 30.0,
        quota_lower = 0.0, quota_upper = 10.0,
        # binary expansion of V
        binary = false, delta_V = 1.0,
        # MIP start (off, as in the checks)
        guess = false, guess_strike = nothing, guess_volume = 15.0,
        # sets and scenario tensors
        n_H = n_H, n_T = n_T, n_Omega = n_Omega,
        sc_prices = sc_prices, sc_p_G = sc_p_G, sc_p_L = sc_p_L, pi = prob,
        # disagreement point
        d_G = d_G, d_L = d_L, W_max = W_max,
    )
end
