# Model BOQ for SketchUp

Measures a SketchUp model and produces a costed bill of quantities, a material list and an Excel file. Rates follow the location you choose.

## Install

1. In SketchUp open **Extensions > Extension Manager > Install Extension**.
2. Pick `dist/model_boq.rbz`.
3. Open **Extensions > Model BOQ**.

## Use

1. Choose the location. Pick **Add another place** for a city that is not listed, and enter its CPWD cost index.
2. On **Elements**, check what each object was read as and correct it where needed. Choices are saved in the model.
3. On **Checks**, fix objects that are not solid or that overlap.
4. On **Rates**, type your local rates over the CPWD ones, or import a CSV with `Code` and `Rate` columns.
5. Export to Excel. Amounts are live formulas.

## What the figures mean

| Basis | Source |
|---|---|
| Measured | Model geometry: volumes, areas with openings deducted, counts |
| Derived | Geometry by a fixed rule: formwork, plaster, putty, paint |
| Allowance | Not in the model. Editable rules of thumb for steel, excavation, concrete beds, frames |

Objects are recognised by IFC type, name, tag, material, then shape. Shape guesses are labelled. Anything unrecognised or not solid is left out of the bill and listed under Checks; it is never estimated silently.

## Limits

- The bill is as good as the model. Overlapping solids are counted twice; only box-shaped overlaps are detected.
- Formwork, plaster and paint areas are not reduced where members meet.
- Curves are measured as the segments SketchUp draws.
- Doors and windows are sized by their component's outer box. An open leaf or swing arc makes them larger.
- Material coefficients are typical values without wastage.

## Rates

Base rates are CPWD Delhi Analysis of Rates 2023, read from [arched.ai](https://arched.ai/resources/dar), a third-party copy. They include labour, 18% GST and 15% contractor profit and overheads. City indices are CPWD building cost indices for 1 April 2025, read mainly from [nsrcivil.in](https://nsrcivil.in/cost-indices/). One index scales every rate for a city, so it reflects the area's general price level, not each material's local price. Verify against CPWD or your state schedule before tendering.

Laminate flooring, pavers, turf, furniture, sanitary fixtures and lights have no rate until you enter one.

## Tested on

SketchUp 2021 on Windows. Written for 2019 and later, but other versions are untested.

## Develop

`python build.py` packages `src/` into `dist/model_boq.rbz`. Tests run inside SketchUp on a blank file:

```
SketchUp.exe -RubyStartup test\in_sketchup.rb test\out\blank.skp
```

The tests clear the open model, so never run them on real work. Results are written to `test/out/result.txt`.
