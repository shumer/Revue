import GitHubAPI

/// The side of a pull request: who is assigned, its labels, milestone, projects, linked issues,
/// notifications, the lock and what maintainers may do. Every change is sent at once and read back.
extension PullRequestStore {
    /// Reads the details, then the projects. Each fails on its own; the pull request stays on screen.
    public func loadDetails() async {
        do {
            details = .loaded(try await client.details(of: ref))
        } catch {
            details = .failed(error)
        }
        do {
            projects = .loaded(try await client.projects(of: ref))
        } catch {
            projects = .failed(error)
        }
    }

    /// The first 100 labels of the repository, for the picker. Asked once.
    public func loadRepositoryLabels() async {
        guard repositoryLabels.value == nil, !repositoryLabels.isLoading else { return }
        repositoryLabels = .loading
        do {
            repositoryLabels = .loaded(try await client.labels(in: ref.repository, page: 1).items)
        } catch {
            repositoryLabels = .failed(error)
        }
    }

    /// The first 100 open milestones of the repository, for the picker. Asked once.
    public func loadMilestones() async {
        guard milestones.value == nil, !milestones.isLoading else { return }
        milestones = .loading
        do {
            milestones = .loaded(try await client.milestones(in: ref.repository, page: 1).items)
        } catch {
            milestones = .failed(error)
        }
    }

    public func setAssigned(_ assigned: Bool, login: String) async {
        let name = login.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        await change { try await self.client.setAssigned(assigned, logins: [name], to: self.ref) }
    }

    public func setLabel(_ name: String, to isSet: Bool) async {
        // Without the labels that are set now, sending a list would wipe them.
        guard let names = details.value?.labelNames(setting: name, to: isSet) else { return }
        await change { try await self.client.setLabels(names, of: self.ref) }
    }

    public func setMilestone(_ milestone: Milestone?) async {
        await change { try await self.client.setMilestone(milestone?.number, of: self.ref) }
    }

    public func setSubscribed(_ subscribed: Bool) async {
        guard let id = pullRequest.value?.nodeId else { return }
        await change { try await self.client.setSubscribed(subscribed, pullRequestID: id) }
    }

    public func setLocked(_ locked: Bool) async {
        await change { try await self.client.setLocked(locked, self.ref) }
    }

    public func setMaintainerCanModify(_ allowed: Bool) async {
        await change { try await self.client.setMaintainerCanModify(allowed, self.ref) }
    }

    /// Sends a change and, when GitHub took it, reads the details again. A refusal is kept by the sender.
    private func change(_ work: @escaping () async throws -> Void) async {
        guard await sender.run(work) != nil else { return }
        await loadDetails()
    }
}
