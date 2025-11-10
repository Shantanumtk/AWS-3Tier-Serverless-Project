# app/main.py
from typing import List

from fastapi import FastAPI, Depends, HTTPException, Response
from fastapi.middleware.cors import CORSMiddleware
from mangum import Mangum
from sqlalchemy.orm import Session

from app.database import Base, engine, get_db
from app.models import User
from app.schemas import UserCreate, UserRead

# Create tables on startup
Base.metadata.create_all(bind=engine)

app = FastAPI(
    title="User Service (FastAPI + RDS + Secrets Manager)",
    version="1.0.0",
)

# CORS so React (localhost + Amplify) can call this API
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],          # later you can restrict to Amplify domain
    allow_credentials=False,
    allow_methods=["*"],
    allow_headers=["*"],
)


# --------- CORS preflight handlers ---------
@app.options("/users")
def options_users() -> Response:
    # 204 No Content, CORS headers will be added by CORSMiddleware
    return Response(status_code=204)


@app.options("/users/{user_id}")
def options_user(user_id: int) -> Response:
    return Response(status_code=204)
# -------------------------------------------


@app.get("/health")
def health():
    """
    Simple health endpoint to verify Lambda/API Gateway/DB wiring.
    """
    return {"status": "ok"}


@app.post("/users", response_model=UserRead, status_code=201)
def create_user(payload: UserCreate, db: Session = Depends(get_db)):
    existing = db.query(User).filter(User.email == payload.email).first()
    if existing:
        raise HTTPException(status_code=400, detail="Email already exists")

    user = User(name=payload.name, email=payload.email)
    db.add(user)
    try:
        db.commit()
    except Exception as e:
        db.rollback()
        raise HTTPException(status_code=500, detail=f"Database error: {e}")
    db.refresh(user)
    return user


@app.get("/users", response_model=List[UserRead])
def list_users(db: Session = Depends(get_db)):
    users = db.query(User).all()
    return users


@app.get("/users/{user_id}", response_model=UserRead)
def get_user(user_id: int, db: Session = Depends(get_db)):
    user = db.query(User).filter(User.id == user_id).first()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")
    return user


@app.put("/users/{user_id}", response_model=UserRead)
def update_user(user_id: int, payload: UserCreate, db: Session = Depends(get_db)):
    user = db.query(User).filter(User.id == user_id).first()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")

    user.name = payload.name
    user.email = payload.email

    try:
        db.commit()
    except Exception as e:
        db.rollback()
        raise HTTPException(status_code=500, detail=f"Database error: {e}")
    db.refresh(user)
    return user


@app.delete("/users/{user_id}")
def delete_user(user_id: int, db: Session = Depends(get_db)):
    user = db.query(User).filter(User.id == user_id).first()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")

    db.delete(user)
    db.commit()
    return {"deleted": True}


# Lambda entrypoint
handler = Mangum(app)
