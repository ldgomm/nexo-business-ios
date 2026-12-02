# Automatic progress commits and pushes

For each verified pass, record the scoped changes separately in Server, Business iOS and Admin iOS. Use José Ruiz for the author and committer. Use the repository email configured for José Ruiz.

CheckpointSet.prepare() prepares all local commits. CheckpointSet.commit_all() commits and publishes them. A runner with a persistent journal can request local commits first and call publish_verified() after checking their receipts. Verify each commit on its named origin branch before announcing completion. The evidence records the branch, checkpoint commit and observed remote head. Resume partially completed pushes using the same IDs.
