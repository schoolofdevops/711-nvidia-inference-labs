# The plain reference service: the classifier behind a small HTTP service, with nothing Triton does for you.
# Built by scripts/build-reference.sh from the Triton image of pins.env.
ARG BASE
FROM ${BASE}
ARG XGBOOST_SPEC
RUN python3 -m pip install --no-cache-dir --break-system-packages "${XGBOOST_SPEC}"
COPY service.py /app/service.py
ENTRYPOINT ["python3", "/app/service.py"]
CMD ["--model", "/data/xgboost.json", "--port", "8400"]
