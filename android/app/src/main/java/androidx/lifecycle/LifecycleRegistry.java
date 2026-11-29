package androidx.lifecycle;

// Minimal lifecycle surface required by the bundled Flutter embedding.
public class LifecycleRegistry extends Lifecycle {
    private State state = State.INITIALIZED;

    public LifecycleRegistry(LifecycleOwner owner) {
    }

    @Override
    public State getCurrentState() {
        return state;
    }

    public void handleLifecycleEvent(Event event) {
        switch (event) {
            case ON_CREATE:
                state = State.CREATED;
                break;
            case ON_START:
                state = State.STARTED;
                break;
            case ON_RESUME:
                state = State.RESUMED;
                break;
            case ON_PAUSE:
                state = State.STARTED;
                break;
            case ON_STOP:
                state = State.CREATED;
                break;
            case ON_DESTROY:
                state = State.DESTROYED;
                break;
            case ON_ANY:
                break;
        }
    }

    @Override
    public void addObserver(LifecycleObserver observer) {
    }

    @Override
    public void removeObserver(LifecycleObserver observer) {
    }
}
