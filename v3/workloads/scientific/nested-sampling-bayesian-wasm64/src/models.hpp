#ifndef NESTED_SAMPLING_MODELS_HPP
#define NESTED_SAMPLING_MODELS_HPP

namespace ns {

enum class ModelKind {
    GaussianShells6D = 0,
    RosenbrockBanana5D = 1,
    ExoplanetRV7D = 2,
};

struct BayesianProblem {
    ModelKind kind;
    int dim;
    int n_live;
    double tol;
    const char* name;
};

// Evaluates log-likelihood L(u) where u in [0, 1]^dim is mapped to physical parameters.
double eval_log_likelihood(const BayesianProblem& prob, const double* u);

// Maps unit hypercube u in [0, 1]^dim to physical parameters theta[0..dim-1].
void map_prior(const BayesianProblem& prob, const double* u, double* theta);

// Initializes synthetic observations for the Exoplanet Radial Velocity problem.
void init_problem_data();

} // namespace ns

#endif
