# FollowWalk 0단계 — penguin_walk 루프 경계

![같은 고정 카메라로 본 t=0.98과 t=0.00](penguin-walk-loop.png)

같은 카메라와 같은 크롭을 적용했다. 왼쪽은 루프 직전이고 오른쪽은 루프가 돌아온 직후다. 몸의 화면 위치와 크기가 눈에 띄게 달라지고 발 실루엣도 바뀐다. `--stride`로 별도 측정한 클립 전체(t=0→1)의 몸 중심 이동은 높이 1 m 기준 전방 259.3 mm, 옆 −53.1 mm다. 이 비교에는 파일 속 이동과 자세 변화가 함께 들어 있으므로, 이동을 상쇄한 뒤 자세만 이어지는지는 추가 검증이 필요하다. 현재 자산의 무보정 loop는 보류한다.

Mac, 저장소 루트에서 재현한다. PNG 원본은 `out/loopcheck/`에 저장된다.

```sh
root="$PWD"
cd Renderer
for t in 0.98 0.0; do
    swift run -c release SplatHarness \
        --asset "$root/App/LifeSize4D/Assets/penguin_walk.splatv" \
        --meta "$root/App/LifeSize4D/Assets/penguin_walk.meta.json" \
        --world --world-dist 2 --real-height 1 --size 800 --focal 850 \
        --color linear --solid --t "$t" --out "$root/out/loopcheck/t$t"
done
```
