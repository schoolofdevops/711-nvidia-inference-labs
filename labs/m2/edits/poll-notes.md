Poll mode applied my edit on its own, within a few seconds, without any request from me.
While the encoder's config was wrong, the repository index still listed the encoder as ready, the old version kept answering, and the log reported a failed load on every poll.
I would not run this mode in production: nobody sees what an edit did to the model before traffic does.
