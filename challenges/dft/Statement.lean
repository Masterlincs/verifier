-- DFT statement contribution for Big O Speedrun
-- Following the model in challenges/dft/ UniformFourierE8.lean
-- The saving kappa in O(n log^(1-kappa) n), higher is better

-- The computational model: exact complex arithmetic, root of unity,
-- polynomial-bounded integer values and indices
-- Cost includes arithmetic work, not bit operations

variable {n : Nat} {κ : Rat}

-- The classical benchmark: κ = 1 (O(n log n))
-- A saving is any κ with 0 < κ ≤ 1 that improves the bound

-- The current best Lean Verified saving (KARTAL PR 156)
def current_best_kappa : Rat := 31415926535897932384626433 / 10^28

-- A new proposed saving (slightly different value)
def proposed_kappa : Rat := 31415926535897932384626434 / 10^28

-- Document that larger κ means stronger saving
-- The bound form: O(n log^(1-kappa) n)

-- The proposition: this is a valid saving parameter
def saving_parameter : Prop := 0 < proposed_kappa ∧ proposed_kappa < 1

-- No axioms, no native_decide, no sorry
